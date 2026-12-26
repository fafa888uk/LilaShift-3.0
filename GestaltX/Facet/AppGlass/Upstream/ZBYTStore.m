//
//  ZBYTStore.m
//  YouTube (com.google.ios.youtube) liquid glass data layer.
//
//  LilaShift port (2026-12-26, checklist item 17): source is
//  blzs Glass Assistant's YouTubeGlassStore (itself a port of
//  VincentGan260/GlassForSlabs ZBYouTubeStore, GPL-3.0-or-later);
//  keys, paths and the write algorithm are upstream's unchanged.
//  Scope, per upstream's own header: only the two experiment
//  flags inside the cold-config BlobStore archive are patched
//  (enableLiquidGlassEffect + liquidGlassEffectStyle, clear
//  style on enable) — that covers the frosted-glass components
//  (player control bar, mini player, ad CTA); the home tab bar
//  is self-drawn UIBlurEffect and does NOT read these flags, so
//  this switch is player-components-only and the catalog copy
//  says so. Container location and granting go through
//  LilaShift's ZBGlassCompat layer; the Swift glue resolves the
//  container through AppGlassStore's metadata-verified
//  discovery first. This file is GPL-3.0-or-later.
//
#import "ZBYTStore.h"

#import <string.h>

static NSString *const kYTBundle = @"com.google.ios.youtube";
static NSString *const kYTBlobFileName = @"[coldConfigGroup]data";
static NSString *const kYTBlobRelPrimary = @"Library/Application Support/com.youtube.AppScoped.BlobStore";
static NSString *const kYTBlobRelLegacy = @"Library/Caches/com.pinterest.PINDiskCache.BlobStorage.AppGlobalScope";
static NSString *const kYTBackupStateName = @"state.plist";
static NSString *const kYTBackupArchiveName = @"original_data.archive";

static const uint64_t kYTFlagEnable = 0x2ba0165ULL;
static const uint64_t kYTFlagStyle  = 0x2ba0166ULL;
static const uint64_t kYTExperimentFlagsField = 346648555ULL;
static const uint64_t kYTStyleRegular = 1;
static const uint64_t kYTStyleClear = 2;

typedef struct {
    BOOL hasEnable;
    BOOL enableValue;
    BOOL hasStyle;
    int64_t styleValue;
} YTFlags;

#pragma mark - Protobuf 线格式

static BOOL YTReadVarint(const uint8_t *bytes, NSUInteger length, NSUInteger *pos, uint64_t *out) {
    uint64_t value = 0;
    unsigned shift = 0;
    NSUInteger i = *pos;
    while (i < length) {
        uint8_t byte = bytes[i++];
        if (shift >= 64) return NO;
        if (shift == 63 && byte > 1) return NO;
        value |= ((uint64_t)(byte & 0x7f)) << shift;
        if ((byte & 0x80) == 0) {
            *pos = i;
            *out = value;
            return YES;
        }
        shift += 7;
    }
    return NO;
}

static void YTAppendVarint(NSMutableData *data, uint64_t value) {
    uint8_t buf[10];
    NSUInteger i = 0;
    while (YES) {
        uint8_t byte = (uint8_t)(value & 0x7f);
        value >>= 7;
        if (value) {
            buf[i++] = (uint8_t)(byte | 0x80);
        } else {
            buf[i++] = byte;
            break;
        }
    }
    [data appendBytes:buf length:i];
}

static void YTAppendTag(NSMutableData *data, uint64_t field, uint32_t wireType) {
    YTAppendVarint(data, (field << 3) | (uint64_t)wireType);
}

static void YTAppendBytesField(NSMutableData *data, uint64_t field, NSData *payload) {
    YTAppendTag(data, field, 2);
    YTAppendVarint(data, payload.length);
    if (payload.length) [data appendData:payload];
}

static BOOL YTReadTag(const uint8_t *bytes, NSUInteger length, NSUInteger *pos,
                      uint64_t *field, uint32_t *wireType) {
    uint64_t tag = 0;
    if (!YTReadVarint(bytes, length, pos, &tag)) return NO;
    uint64_t f = tag >> 3;
    uint32_t wt = (uint32_t)(tag & 7);
    if (f == 0) return NO;
    *field = f;
    *wireType = wt;
    return YES;
}

static BOOL YTSkipField(const uint8_t *bytes, NSUInteger length, NSUInteger *pos, uint32_t wireType) {
    switch (wireType) {
        case 0: {
            uint64_t ignored = 0;
            return YTReadVarint(bytes, length, pos, &ignored);
        }
        case 1:
            if (length < 8 || length - *pos < 8) return NO;
            *pos += 8;
            return YES;
        case 2: {
            uint64_t len = 0;
            if (!YTReadVarint(bytes, length, pos, &len)) return NO;
            if (len > (uint64_t)(length - *pos)) return NO;
            *pos += (NSUInteger)len;
            return YES;
        }
        case 5:
            if (length < 4 || length - *pos < 4) return NO;
            *pos += 4;
            return YES;
        default:
            return NO;
    }
}

#pragma mark - 标志解析

static BOOL YTParseFlagValue(NSData *valueData, BOOL *hasBool, BOOL *boolValue,
                             BOOL *hasInt, int64_t *intValue) {
    const uint8_t *b = valueData.bytes;
    NSUInteger n = valueData.length, p = 0;
    while (p < n) {
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return NO;
        if (field == 1 && wt == 0) {
            uint64_t v = 0;
            if (!YTReadVarint(b, n, &p, &v)) return NO;
            if (hasBool) *hasBool = YES;
            if (boolValue) *boolValue = (v != 0);
        } else if (field == 2 && wt == 0) {
            uint64_t v = 0;
            if (!YTReadVarint(b, n, &p, &v)) return NO;
            if (hasInt) *hasInt = YES;
            if (intValue) *intValue = (int64_t)v;
        } else {
            if (!YTSkipField(b, n, &p, wt)) return NO;
        }
    }
    return YES;
}

static BOOL YTParseExperimentFlags(NSData *sub, YTFlags *flags) {
    const uint8_t *b = sub.bytes;
    NSUInteger n = sub.length, p = 0;
    while (p < n) {
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return NO;
        if (field == 1 && wt == 2) {
            uint64_t len = 0;
            if (!YTReadVarint(b, n, &p, &len)) return NO;
            if (len > (uint64_t)(n - p)) return NO;
            NSData *entry = [sub subdataWithRange:NSMakeRange(p, (NSUInteger)len)];
            p += (NSUInteger)len;
            const uint8_t *eb = entry.bytes;
            NSUInteger en = entry.length, ep = 0;
            uint64_t key = 0;
            BOOL hasKey = NO, hasVal = NO;
            NSUInteger valLoc = 0, valLen = 0;
            while (ep < en) {
                uint64_t ef = 0;
                uint32_t ewt = 0;
                if (!YTReadTag(eb, en, &ep, &ef, &ewt)) return NO;
                if (ef == 1 && ewt == 0) {
                    uint64_t v = 0;
                    if (!YTReadVarint(eb, en, &ep, &v)) return NO;
                    if (!hasKey) { key = v; hasKey = YES; }
                } else if (ef == 2 && ewt == 2) {
                    uint64_t vl = 0;
                    if (!YTReadVarint(eb, en, &ep, &vl)) return NO;
                    if (vl > (uint64_t)(en - ep)) return NO;
                    if (!hasVal) {
                        hasVal = YES;
                        valLoc = ep;
                        valLen = (NSUInteger)vl;
                    }
                    ep += (NSUInteger)vl;
                } else {
                    if (!YTSkipField(eb, en, &ep, ewt)) return NO;
                }
            }
            if (!hasKey || !hasVal) continue;
            if (key != kYTFlagEnable && key != kYTFlagStyle) continue;
            NSData *valData = [entry subdataWithRange:NSMakeRange(valLoc, valLen)];
            BOOL hasBool = NO, boolVal = NO, hasInt = NO;
            int64_t intVal = 0;
            if (!YTParseFlagValue(valData, &hasBool, &boolVal, &hasInt, &intVal)) return NO;
            if (key == kYTFlagEnable && hasBool) {
                flags->hasEnable = YES;
                flags->enableValue = boolVal;
            } else if (key == kYTFlagStyle && hasInt) {
                flags->hasStyle = YES;
                flags->styleValue = intVal;
            }
        } else {
            if (!YTSkipField(b, n, &p, wt)) return NO;
        }
    }
    return YES;
}

static BOOL YTParsePayload(NSData *payload, YTFlags *flags, BOOL *foundExperiment) {
    memset(flags, 0, sizeof(*flags));
    if (foundExperiment) *foundExperiment = NO;
    const uint8_t *b = payload.bytes;
    NSUInteger n = payload.length, p = 0;
    while (p < n) {
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return NO;
        if (field == kYTExperimentFlagsField && wt == 2) {
            uint64_t len = 0;
            if (!YTReadVarint(b, n, &p, &len)) return NO;
            if (len > (uint64_t)(n - p)) return NO;
            NSData *sub = [payload subdataWithRange:NSMakeRange(p, (NSUInteger)len)];
            p += (NSUInteger)len;
            if (foundExperiment) *foundExperiment = YES;
            if (!YTParseExperimentFlags(sub, flags)) return NO;
        } else {
            if (!YTSkipField(b, n, &p, wt)) return NO;
        }
    }
    return YES;
}

#pragma mark - 标志改写

static NSData *YTPatchFlagValue(NSData *valueData, BOOL isBool, uint64_t newValue) {
    const uint8_t *b = valueData.bytes;
    NSUInteger n = valueData.length, p = 0;
    NSMutableData *out = [NSMutableData data];
    uint64_t targetField = isBool ? 1 : 2;
    BOOL replaced = NO;
    while (p < n) {
        NSUInteger start = p;
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return nil;
        if (!YTSkipField(b, n, &p, wt)) return nil;
        if (field == targetField && wt == 0 && !replaced) {
            YTAppendVarint(out, (targetField << 3) | 0);
            YTAppendVarint(out, newValue);
            replaced = YES;
        } else {
            [out appendBytes:b + start length:p - start];
        }
    }
    if (!replaced) {
        YTAppendVarint(out, (targetField << 3) | 0);
        YTAppendVarint(out, newValue);
    }
    return out;
}

static NSData *YTNewMapEntry(uint64_t key, BOOL isBool, uint64_t value) {
    NSMutableData *val = [NSMutableData data];
    YTAppendVarint(val, ((isBool ? 1ULL : 2ULL) << 3) | 0);
    YTAppendVarint(val, value);
    NSMutableData *entry = [NSMutableData data];
    YTAppendVarint(entry, 0x08);
    YTAppendVarint(entry, key);
    YTAppendBytesField(entry, 2, val);
    return entry;
}

static NSData *YTPatchMapEntry(NSData *entry, BOOL isBool, uint64_t value) {
    const uint8_t *b = entry.bytes;
    NSUInteger n = entry.length, p = 0;
    NSMutableData *out = [NSMutableData data];
    BOOL replaced = NO;
    while (p < n) {
        NSUInteger start = p;
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return nil;
        if (field == 2 && wt == 2) {
            uint64_t len = 0;
            if (!YTReadVarint(b, n, &p, &len)) return nil;
            if (len > (uint64_t)(n - p)) return nil;
            NSData *valData = [entry subdataWithRange:NSMakeRange(p, (NSUInteger)len)];
            p += (NSUInteger)len;
            if (!replaced) {
                NSData *patchedVal = YTPatchFlagValue(valData, isBool, value);
                if (!patchedVal) return nil;
                YTAppendBytesField(out, 2, patchedVal);
                replaced = YES;
            } else {
                [out appendBytes:b + start length:p - start];
            }
        } else {
            if (!YTSkipField(b, n, &p, wt)) return nil;
            [out appendBytes:b + start length:p - start];
        }
    }
    if (!replaced) {
        NSData *patchedVal = YTPatchFlagValue([NSData data], isBool, value);
        if (!patchedVal) return nil;
        YTAppendBytesField(out, 2, patchedVal);
    }
    return out;
}

static BOOL YTReadMapEntryKey(NSData *entry, uint64_t *outKey, BOOL *hasKeyOut) {
    const uint8_t *b = entry.bytes;
    NSUInteger n = entry.length, p = 0;
    BOOL hasKey = NO;
    uint64_t key = 0;
    while (p < n) {
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return NO;
        if (field == 1 && wt == 0) {
            uint64_t v = 0;
            if (!YTReadVarint(b, n, &p, &v)) return NO;
            if (!hasKey) { key = v; hasKey = YES; }
        } else {
            if (!YTSkipField(b, n, &p, wt)) return NO;
        }
    }
    if (outKey) *outKey = key;
    if (hasKeyOut) *hasKeyOut = hasKey;
    return YES;
}

static NSData *YTPatchExperimentFlags(NSData *sub, BOOL enable, uint64_t style) {
    const uint8_t *b = sub.bytes;
    NSUInteger n = sub.length, p = 0;
    NSMutableData *out = [NSMutableData data];
    BOOL sawEnable = NO, sawStyle = NO;
    while (p < n) {
        NSUInteger start = p;
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return nil;
        if (field == 1 && wt == 2) {
            uint64_t len = 0;
            if (!YTReadVarint(b, n, &p, &len)) return nil;
            if (len > (uint64_t)(n - p)) return nil;
            NSData *entry = [sub subdataWithRange:NSMakeRange(p, (NSUInteger)len)];
            p += (NSUInteger)len;
            uint64_t key = 0;
            BOOL hasKey = NO;
            if (!YTReadMapEntryKey(entry, &key, &hasKey)) return nil;
            if (hasKey && key == kYTFlagEnable) {
                NSData *patched = YTPatchMapEntry(entry, YES, enable ? 1 : 0);
                if (!patched) return nil;
                YTAppendBytesField(out, 1, patched);
                sawEnable = YES;
            } else if (hasKey && key == kYTFlagStyle) {
                NSData *patched = YTPatchMapEntry(entry, NO, style);
                if (!patched) return nil;
                YTAppendBytesField(out, 1, patched);
                sawStyle = YES;
            } else {
                [out appendBytes:b + start length:p - start];
            }
        } else {
            if (!YTSkipField(b, n, &p, wt)) return nil;
            [out appendBytes:b + start length:p - start];
        }
    }
    if (!sawEnable) {
        YTAppendBytesField(out, 1, YTNewMapEntry(kYTFlagEnable, YES, enable ? 1 : 0));
    }
    if (!sawStyle) {
        YTAppendBytesField(out, 1, YTNewMapEntry(kYTFlagStyle, NO, style));
    }
    return out;
}

static NSData *YTPatchPayload(NSData *payload, BOOL enable, uint64_t style, NSUInteger *experimentCount) {
    const uint8_t *b = payload.bytes;
    NSUInteger n = payload.length, p = 0;
    NSMutableData *out = [NSMutableData data];
    NSUInteger count = 0;
    while (p < n) {
        NSUInteger start = p;
        uint64_t field = 0;
        uint32_t wt = 0;
        if (!YTReadTag(b, n, &p, &field, &wt)) return nil;
        if (field == kYTExperimentFlagsField) {
            if (wt != 2) return nil;
            uint64_t len = 0;
            if (!YTReadVarint(b, n, &p, &len)) return nil;
            if (len > (uint64_t)(n - p)) return nil;
            NSData *sub = [payload subdataWithRange:NSMakeRange(p, (NSUInteger)len)];
            p += (NSUInteger)len;
            NSData *patchedSub = YTPatchExperimentFlags(sub, enable, style);
            if (!patchedSub) return nil;
            YTAppendBytesField(out, field, patchedSub);
            count++;
        } else {
            if (!YTSkipField(b, n, &p, wt)) return nil;
            [out appendBytes:b + start length:p - start];
        }
    }
    if (experimentCount) *experimentCount = count;
    if (count == 0) return nil;
    return out;
}

#pragma mark - NSKeyedArchiver 归档与备份

static NSError *YTError(NSString *message) {
    return [NSError errorWithDomain:@"YouTubeGlass" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"YouTube 操作失败"}];
}

static NSData *YTExtractPayload(NSData *archive, NSError **error) {
    if (!archive.length) {
        if (error) *error = YTError(@"Blob 归档为空");
        return nil;
    }
    NSError *perr = nil;
    id root = [NSPropertyListSerialization propertyListWithData:archive
                                                       options:NSPropertyListMutableContainers
                                                        format:NULL
                                                         error:&perr];
    if (![root isKindOfClass:NSDictionary.class]) {
        if (error) {
            *error = YTError([NSString stringWithFormat:@"Blob 归档格式异常：%@",
                              perr.localizedDescription ?: @"不是属性列表"]);
        }
        return nil;
    }
    id objs = ((NSDictionary *)root)[@"$objects"];
    if (![objs isKindOfClass:NSArray.class]) {
        if (error) *error = YTError(@"Blob 归档缺少 $objects");
        return nil;
    }
    for (id obj in (NSArray *)objs) {
        if (![obj isKindOfClass:NSDictionary.class]) continue;
        id payload = ((NSDictionary *)obj)[@"NS.data"];
        if ([payload isKindOfClass:NSData.class]) return payload;
    }
    if (error) *error = YTError(@"Blob 归档缺少 NS.data");
    return nil;
}

static NSData *YTArchiveWithPayload(NSData *archive, NSData *payload, NSError **error) {
    NSError *perr = nil;
    id root = [NSPropertyListSerialization propertyListWithData:archive
                                                       options:NSPropertyListMutableContainers
                                                        format:NULL
                                                         error:&perr];
    if (![root isKindOfClass:NSDictionary.class]) {
        if (error) {
            *error = YTError([NSString stringWithFormat:@"Blob 归档格式异常：%@",
                              perr.localizedDescription ?: @"不是属性列表"]);
        }
        return nil;
    }
    id objs = ((NSDictionary *)root)[@"$objects"];
    if (![objs isKindOfClass:NSMutableArray.class]) {
        if (error) *error = YTError(@"Blob 归档缺少可用的 $objects");
        return nil;
    }
    NSMutableDictionary *holder = nil;
    for (id obj in (NSMutableArray *)objs) {
        if (![obj isKindOfClass:NSMutableDictionary.class]) continue;
        id old = ((NSMutableDictionary *)obj)[@"NS.data"];
        if ([old isKindOfClass:NSData.class]) {
            holder = (NSMutableDictionary *)obj;
            break;
        }
    }
    if (!holder) {
        if (error) *error = YTError(@"Blob 归档缺少 NS.data");
        return nil;
    }
    holder[@"NS.data"] = payload;
    NSError *serr = nil;
    NSData *out = [NSPropertyListSerialization dataWithPropertyList:root
                                                            format:NSPropertyListBinaryFormat_v1_0
                                                           options:0
                                                             error:&serr];
    if (!out.length) {
        if (error) {
            *error = YTError([NSString stringWithFormat:@"重新序列化归档失败：%@",
                              serr.localizedDescription ?: @"unknown"]);
        }
        return nil;
    }
    return out;
}

static NSString *YTBackupDirPath(void) {
    return ZBBackupDir(@"YouTube");
}

static NSString *YTStatePath(void) {
    return [YTBackupDirPath() stringByAppendingPathComponent:kYTBackupStateName];
}

static NSString *YTArchivePath(void) {
    return [YTBackupDirPath() stringByAppendingPathComponent:kYTBackupArchiveName];
}

static NSDictionary *YTLoadState(void) {
    NSData *data = ZBReadData(YTStatePath(), nil);
    if (!data.length) return nil;
    id pl = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    return [pl isKindOfClass:NSDictionary.class] ? pl : nil;
}

static BOOL YTSaveState(NSDictionary *state) {
    NSError *err = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state
                                                             format:NSPropertyListBinaryFormat_v1_0
                                                            options:0
                                                              error:&err];
    if (!data.length) return NO;
    return ZBWriteData(YTStatePath(), data, &err);
}

static YTFlags YTFlagsFromState(NSDictionary *state) {
    YTFlags flags;
    memset(&flags, 0, sizeof(flags));
    flags.hasEnable = [state[@"hasEnable"] boolValue];
    flags.enableValue = [state[@"enableOriginal"] boolValue];
    flags.hasStyle = [state[@"hasStyle"] boolValue];
    flags.styleValue = [state[@"styleOriginal"] longLongValue];
    return flags;
}

static NSString *YTFlagSummary(YTFlags flags) {
    NSString *e = flags.hasEnable ? (flags.enableValue ? @"true" : @"false") : @"缺失";
    NSString *s = flags.hasStyle ? [NSString stringWithFormat:@"%lld", (long long)flags.styleValue] : @"缺失";
    return [NSString stringWithFormat:@"enable=%@ style=%@", e, s];
}

static BOOL YTFlagsEnabled(YTFlags flags) {
    return flags.hasEnable && flags.enableValue && flags.hasStyle &&
           (flags.styleValue == (int64_t)kYTStyleRegular || flags.styleValue == (int64_t)kYTStyleClear);
}

#pragma mark - 容器定位与写入

static NSDictionary *YTResolveBlob(NSString *container, NSString *preferredRel, BOOL needExistingFile, NSMutableString *log) {
    if (!container.length) return nil;
    [log appendFormat:@"数据容器：%@\n", container];
    NSMutableArray<NSString *> *rels = [NSMutableArray array];
    if (preferredRel.length) [rels addObject:preferredRel];
    if (![rels containsObject:kYTBlobRelPrimary]) [rels addObject:kYTBlobRelPrimary];
    if (![rels containsObject:kYTBlobRelLegacy]) [rels addObject:kYTBlobRelLegacy];
    for (NSString *rel in rels) {
        NSString *base = [container stringByAppendingPathComponent:rel];
        int64_t token = 0; // 基底已对容器根授权（GPWithContainer）
        NSString *path = [base stringByAppendingPathComponent:kYTBlobFileName];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        BOOL exists = attrs && [attrs[NSFileType] isEqual:NSFileTypeRegular] &&
                      [attrs[NSFileSize] unsignedLongLongValue] > 0;
        BOOL usable = needExistingFile ? exists : (exists || ZBIsDirectory(base));
        if (usable) {
            return @{@"container": container, @"base": base, @"path": path, @"rel": rel,
                     @"handle": @(token), @"exists": @(exists)};
        }
    }
    return nil;
}

static NSDictionary *YTEnsureBaseline(NSString *container, NSString *baseRel,
                                      NSData *originalArchive, YTFlags originalFlags,
                                      NSMutableString *log) {
    NSDictionary *state = YTLoadState();
    if (state && [state[@"container"] isKindOfClass:NSString.class] &&
        ![ZBIdentity((NSString *)state[@"container"]) isEqualToString:ZBIdentity(container)]) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *stamp = ZBTimestamp();
        NSString *dir = YTBackupDirPath();
        NSString *staleState = [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"state-stale-%@.plist", stamp]];
        NSString *staleArchive = [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"original-stale-%@.archive", stamp]];
        if ([fm fileExistsAtPath:YTStatePath()]) {
            [fm moveItemAtPath:YTStatePath() toPath:staleState error:nil];
        }
        if ([fm fileExistsAtPath:YTArchivePath()]) {
            [fm moveItemAtPath:YTArchivePath() toPath:staleArchive error:nil];
        }
        [log appendFormat:@"数据容器已变化，旧备份归档为 state-stale-%@.plist\n", stamp];
        state = nil;
    }
    if (state) {
        YTFlags saved = YTFlagsFromState(state);
        [log appendFormat:@"沿用已有原始备份（%@）\n", YTFlagSummary(saved)];
        return state;
    }
    NSDictionary *newState = @{
        @"container": ZBIdentity(container) ?: @"",
        @"baseRel": baseRel ?: kYTBlobRelPrimary,
        @"hasEnable": @(originalFlags.hasEnable),
        @"enableOriginal": @(originalFlags.enableValue),
        @"hasStyle": @(originalFlags.hasStyle),
        @"styleOriginal": @(originalFlags.styleValue),
        @"savedAt": [NSDate date],
    };
    if (!ZBWriteData(YTArchivePath(), originalArchive, nil)) {
        [log appendString:@"保存原始归档备份失败\n"];
        return nil;
    }
    if (!YTSaveState(newState)) {
        [log appendString:@"保存原始状态备份失败\n"];
        return nil;
    }
    [log appendFormat:@"已保存原始备份：%@（%@）\n", YTStatePath(), YTFlagSummary(originalFlags)];
    return newState;
}

static NSDictionary *YTWriteAndVerify(NSDictionary *blob, NSData *rollbackArchive, NSData *newArchive,
                                  YTFlags expected, NSString *successMessage, NSMutableString *log) {
    NSString *path = blob[@"path"];
    NSError *werr = nil;
    if (!ZBWritePreserve(path, newArchive, &werr)) {
        [log appendFormat:@"写入失败：%@\n", werr.localizedDescription ?: @"写入被拒绝"];
        ZBDebugLog(@"youtube write FAILED path=%@ err=%@", path, werr.localizedDescription ?: @"?");
        return ZBResDict(NO, @"写入 YouTube 冷配置失败，未修改文件", log, nil);
    }
    NSData *after = ZBReadData(path, nil);
    BOOL same = [after isEqualToData:newArchive];
    NSError *perr = nil;
    NSData *afterPayload = YTExtractPayload(after, &perr);
    YTFlags afterFlags;
    memset(&afterFlags, 0, sizeof(afterFlags));
    BOOL foundExp = NO;
    BOOL parseOK = afterPayload.length && YTParsePayload(afterPayload, &afterFlags, &foundExp);
    BOOL flagsOK = parseOK && foundExp &&
                   afterFlags.hasEnable && afterFlags.enableValue == expected.enableValue &&
                   afterFlags.hasStyle && afterFlags.styleValue == expected.styleValue;
    [log appendFormat:@"回读校验：文件%@（%lu bytes），标志 %@（%@）\n",
                      same ? @"一致" : @"不一致", (unsigned long)after.length,
                      YTFlagSummary(afterFlags), flagsOK ? @"符合预期" : @"不符合预期"];
    if (!same || !flagsOK) {
        NSError *rerr = nil;
        BOOL rolled = ZBWritePreserve(path, rollbackArchive, &rerr);
        [log appendFormat:@"写入校验失败，回滚：%@\n", rolled ? @"成功" : @"失败"];
        ZBDebugLog(@"youtube verify FAILED rolled=%d path=%@", rolled, path);
        return ZBResDict(NO, rolled ? @"写入校验失败，已恢复原文件" : @"写入校验失败且回滚未完成", log, nil);
    }
    ZBDebugLog(@"youtube write OK path=%@ flags=%@", path, YTFlagSummary(afterFlags));
    return ZBResDict(YES, successMessage, log, @{@"enabled": @(YTFlagsEnabled(afterFlags))});
}

#pragma mark - Store

// 私有接口（slabs 原在 ZBStores.h 声明，移植后收进本文件）
@interface ZBYTStoreInternal : NSObject
+ (NSDictionary *)inspectContainer:(NSString *)container log:(NSMutableString *)log;
+ (NSDictionary *)setEnabled:(BOOL)enabled container:(NSString *)container log:(NSMutableString *)log;
+ (NSDictionary *)restoreContainer:(NSString *)container log:(NSMutableString *)log;
@end

@implementation ZBYTStoreInternal

+ (NSDictionary *)inspectContainer:(NSString *)container log:(NSMutableString *)log {
    NSDictionary *blob = YTResolveBlob(container, nil, YES, log);
    if (!blob) {
        return ZBResDict(NO, @"未找到 YouTube 冷配置，请先打开 YouTube 一次并完全退出", log, nil);
    }
    int64_t token = [blob[@"handle"] longLongValue];
    @try {
        NSString *path = blob[@"path"];
        NSData *archive = ZBReadData(path, nil);
        [log appendFormat:@"目标文件：%@\n", path];
        [log appendFormat:@"归档大小：%lu bytes\n", (unsigned long)archive.length];
        if (!archive.length) {
            return ZBResDict(NO, @"读取 YouTube 冷配置失败", log, nil);
        }
        NSError *perr = nil;
        NSData *payload = YTExtractPayload(archive, &perr);
        if (!payload.length) {
            [log appendFormat:@"解析 Blob 归档失败：%@\n", perr.localizedDescription ?: @"未知格式"];
            return ZBResDict(NO, @"YouTube 冷配置格式无法识别", log, nil);
        }
        YTFlags flags;
        BOOL foundExp = NO;
        if (!YTParsePayload(payload, &flags, &foundExp)) {
            return ZBResDict(NO, @"解析 YouTube 冷配置失败", log, nil);
        }
        [log appendFormat:@"ColdConfig 载荷：%lu bytes，experimentFlags：%@\n",
                          (unsigned long)payload.length, foundExp ? @"已找到" : @"未找到"];
        [log appendFormat:@"实验标志：%@（0x%llx / 0x%llx）\n", YTFlagSummary(flags),
                          (unsigned long long)kYTFlagEnable, (unsigned long long)kYTFlagStyle];
        BOOL enabled = YTFlagsEnabled(flags);
        NSString *message = nil;
        if (enabled) {
            message = flags.styleValue == (int64_t)kYTStyleClear
                ? @"当前状态：已开启液态玻璃（播放器控制栏等组件，clear 风格）"
                : @"当前状态：已开启液态玻璃（播放器控制栏等组件，regular 风格）";
        } else if (flags.hasEnable && flags.enableValue && flags.hasStyle && flags.styleValue != 0) {
            message = [NSString stringWithFormat:@"当前状态：开关已开启但样式 %lld 未生效",
                       (long long)flags.styleValue];
        } else {
            message = @"当前状态：未开启液态玻璃";
        }
        return ZBResDict(YES, message, log, @{@"enabled": @(enabled), @"style": @(flags.styleValue)});
    } @finally {
    }
}

+ (NSDictionary *)setEnabled:(BOOL)enabled container:(NSString *)container log:(NSMutableString *)log {
    NSDictionary *blob = YTResolveBlob(container, nil, YES, log);
    if (!blob) {
        return ZBResDict(NO, @"未找到 YouTube 冷配置，请先打开 YouTube 一次并完全退出", log, nil);
    }
    int64_t token = [blob[@"handle"] longLongValue];
    @try {
        NSString *path = blob[@"path"];
        NSData *origArchive = ZBReadData(path, nil);
        [log appendFormat:@"目标文件：%@\n", path];
        if (!origArchive.length) {
            return ZBResDict(NO, @"读取 YouTube 冷配置失败", log, nil);
        }
        NSError *perr = nil;
        NSData *origPayload = YTExtractPayload(origArchive, &perr);
        if (!origPayload.length) {
            [log appendFormat:@"解析 Blob 归档失败：%@\n", perr.localizedDescription ?: @"未知格式"];
            return ZBResDict(NO, @"YouTube 冷配置格式无法识别，未修改", log, nil);
        }
        YTFlags origFlags;
        BOOL foundExp = NO;
        if (!YTParsePayload(origPayload, &origFlags, &foundExp) || !foundExp) {
            [log appendString:@"未找到 experimentFlags，未修改\n"];
            return ZBResDict(NO, @"YouTube 冷配置结构不兼容，未修改", log, nil);
        }
        [log appendFormat:@"当前标志：%@\n", YTFlagSummary(origFlags)];
        uint64_t targetStyle = enabled ? kYTStyleClear : 0;
        if (enabled) {
            NSDictionary *state = YTEnsureBaseline(blob[@"container"], blob[@"rel"],
                                                   origArchive, origFlags, log);
            if (!state) {
                return ZBResDict(NO, @"保存原始备份失败，未修改", log, nil);
            }
        }
        NSUInteger count = 0;
        NSData *newPayload = YTPatchPayload(origPayload, enabled, targetStyle, &count);
        if (!newPayload.length) {
            [log appendString:@"未找到 experimentFlags 或结构不兼容，未修改\n"];
            return ZBResDict(NO, @"YouTube 冷配置结构不兼容，未修改", log, nil);
        }
        [log appendFormat:@"已重建 ColdConfig 载荷：%lu -> %lu bytes（experimentFlags %lu 处）\n",
                          (unsigned long)origPayload.length, (unsigned long)newPayload.length,
                          (unsigned long)count];
        NSData *newArchive = YTArchiveWithPayload(origArchive, newPayload, &perr);
        if (!newArchive.length) {
            [log appendFormat:@"重建归档失败：%@\n", perr.localizedDescription ?: @"unknown"];
            return ZBResDict(NO, @"生成新配置失败，未修改", log, nil);
        }
        YTFlags expected;
        memset(&expected, 0, sizeof(expected));
        expected.hasEnable = YES;
        expected.enableValue = enabled;
        expected.hasStyle = YES;
        expected.styleValue = (int64_t)targetStyle;
        NSString *message = enabled
            ? @"已开启 YouTube 液态玻璃（播放器控制栏等组件），请重新打开 YouTube"
            : @"已关闭 YouTube 液态玻璃，请重新打开 YouTube";
        return YTWriteAndVerify(blob, origArchive, newArchive, expected, message, log);
    } @finally {
    }
}

+ (NSDictionary *)restoreContainer:(NSString *)container log:(NSMutableString *)log {
    /* 基底无旧版备份迁移（slabs 的 ZBMigrateLegacyBackups 不移植） */
    NSDictionary *state = YTLoadState();
    NSData *backupArchive = ZBReadData(YTArchivePath(), nil);
    NSString *preferredRel = nil;
    if ([state[@"baseRel"] isKindOfClass:NSString.class]) preferredRel = state[@"baseRel"];
    NSDictionary *blob = YTResolveBlob(container, preferredRel, NO, log);
    if (!blob) {
        return ZBResDict(NO, @"未找到 YouTube 冷配置目录，请先打开 YouTube 一次", log, nil);
    }
    int64_t token = [blob[@"handle"] longLongValue];
    @try {
        NSString *path = blob[@"path"];
        [log appendFormat:@"目标文件：%@\n", path];
        BOOL fileExists = ZBFileExists(path) && !ZBIsDirectory(path);
        BOOL stateValid = state && [state[@"container"] isKindOfClass:NSString.class] &&
                          [ZBIdentity(state[@"container"]) isEqualToString:ZBIdentity(blob[@"container"])];
        if (!fileExists) {
            if (stateValid && backupArchive.length) {
                [log appendString:@"当前没有冷配置文件，回退写入原始归档备份\n"];
                NSError *werr = nil;
                if (!ZBWritePreserve(path, backupArchive, &werr)) {
                    [log appendFormat:@"写入原始备份失败：%@\n", werr.localizedDescription ?: @"写入被拒绝"];
                    return ZBResDict(NO, @"还原 YouTube 原始备份失败", log, nil);
                }
                NSData *after = ZBReadData(path, nil);
                BOOL same = [after isEqualToData:backupArchive];
                [log appendFormat:@"恢复备份回读：%@（%lu bytes）\n",
                                  same ? @"一致" : @"不一致", (unsigned long)after.length];
                if (!same) return ZBResDict(NO, @"还原后回读不一致", log, nil);
                YTFlags expected = YTFlagsFromState(state);
                return ZBResDict(YES, @"已还原 YouTube 原始配置，请重新打开 YouTube", log,
                             @{@"enabled": @(YTFlagsEnabled(expected))});
            }
            return ZBResDict(NO, @"未找到 YouTube 冷配置文件或可用备份", log, nil);
        }
        NSData *currentArchive = ZBReadData(path, nil);
        if (!currentArchive.length) {
            return ZBResDict(NO, @"读取 YouTube 冷配置失败", log, nil);
        }
        if (!stateValid) {
            [log appendString:@"没有当前数据容器的原始备份，改为关闭写入\n"];
            return ZBResDict(NO, @"未找到 YouTube 原始备份，无法按基线还原", log, nil);
        }
        YTFlags original = YTFlagsFromState(state);
        NSError *perr = nil;
        NSData *payload = YTExtractPayload(currentArchive, &perr);
        if (!payload.length) {
            [log appendFormat:@"解析 Blob 归档失败：%@\n", perr.localizedDescription ?: @"未知格式"];
            return ZBResDict(NO, @"YouTube 冷配置格式无法识别，未修改", log, nil);
        }
        YTFlags currentFlags;
        BOOL foundExp = NO;
        if (!YTParsePayload(payload, &currentFlags, &foundExp)) {
            return ZBResDict(NO, @"解析 YouTube 冷配置失败，未修改", log, nil);
        }
        [log appendFormat:@"当前标志：%@，原始标志：%@\n",
                          YTFlagSummary(currentFlags), YTFlagSummary(original)];
        NSUInteger count = 0;
        NSData *newPayload = YTPatchPayload(payload, original.enableValue ? YES : NO,
                                            (uint64_t)original.styleValue, &count);
        if (!newPayload.length) {
            [log appendString:@"未找到 experimentFlags 或结构不兼容，未修改\n"];
            return ZBResDict(NO, @"YouTube 冷配置结构不兼容，未修改", log, nil);
        }
        [log appendFormat:@"已重建 ColdConfig 载荷：%lu -> %lu bytes（experimentFlags %lu 处）\n",
                          (unsigned long)payload.length, (unsigned long)newPayload.length,
                          (unsigned long)count];
        NSData *newArchive = YTArchiveWithPayload(currentArchive, newPayload, &perr);
        if (!newArchive.length) {
            [log appendFormat:@"重建归档失败：%@\n", perr.localizedDescription ?: @"unknown"];
            return ZBResDict(NO, @"生成还原配置失败，未修改", log, nil);
        }
        return YTWriteAndVerify(blob, currentArchive, newArchive, original,
                                @"已还原 YouTube 原始配置，请重新打开 YouTube", log);
    } @finally {
    }
}

@end

#pragma mark - 基底模块接口（Taobao/JD 同款签名）

NSString *ZBYTBackupRoot(void) { return ZBBackupDir(@"YouTube"); }
NSDictionary *ZBYTDiscover(void) { return ZBDiscover(kYTBundle); }
NSDictionary *ZBYTInspect(NSString *container) {
    return ZBWithContainer(container, @"YouTube", ^NSDictionary *(NSString *root) {
        NSMutableString *log = [NSMutableString string];
        NSDictionary *r = [ZBYTStoreInternal inspectContainer:root log:log];
        NSMutableDictionary *out = [r mutableCopy];
        out[@"container"] = root;
        out[@"version"] = @"未知";
        NSDictionary *state = YTLoadState();
        out[@"canRestore"] = @(state && [state[@"container"] isKindOfClass:NSString.class] &&
                                [ZBIdentity(state[@"container"]) isEqualToString:ZBIdentity(root)]);
        return out;
    });
}
NSDictionary *ZBYTSetEnabled(NSString *container, BOOL enabled) {
    return ZBWithContainer(container, @"YouTube", ^NSDictionary *(NSString *root) {
        NSMutableString *log = [NSMutableString string];
        return [ZBYTStoreInternal setEnabled:enabled container:root log:log];
    });
}
NSDictionary *ZBYTRestoreOriginal(NSString *container) {
    return ZBWithContainer(container, @"YouTube", ^NSDictionary *(NSString *root) {
        NSMutableString *log = [NSMutableString string];
        return [ZBYTStoreInternal restoreContainer:root log:log];
    });
}
