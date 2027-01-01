// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheTokenAccess.m
//  Splork

#import "CacheTokenAccess.h"

// LilaShift port (2026-12-22, feat/splork-mgcache):
// The plist R/W actions below (read info / reversible R/W test / write
// region code / restore backup) are staged from huami1314/splork
// (commit 316686f), unchanged. Token acquisition is NOT splork's
// in-file implementation and NOT the earlier SplorkParentGrant adapter
// that routed the parent grant through LilaShift's Facet
// hd_grant_path(): it delegates wholesale to the GestaltX 1.2.0 backend
// imported alongside this file — GXMGTokenAccess for the route split
// (needRace, NoGroup, race with legacy fallback) and GXHotd0gAccess
// for the iOS 27.3+ parent grant (direct bookmark, then
// PhotosFileProvider traversal / LocalStorage fid channels). The
// adapter and its "unverified on 27.3+" caveat are gone; whether the
// three parent-grant channels actually succeed on iOS 27.3+ remains a
// device-verification item, now answerable from the per-route
// diagnostics merged into the result dictionary (route / mode /
// parentRoute / parentHandle / errorCode).
#import "GXHotd0gAccess.h"
#import "GXMGTokenAccess.h"

#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <stdarg.h>
#import <string.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString *const kMGCaches =
    @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches";
static NSString *const kMGPlist =
    @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist";
static NSString *const kMGRemoteKey = @"h63QSdBCiT/z0WU6rdQv6Q";

static void MLog(NSMutableArray<NSString *> *lines, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
static void MLog(NSMutableArray<NSString *> *lines, NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    NSLog(@"[cache] %@", line);
    fprintf(stdout, "[cache] %s\n", line.UTF8String ?: "");
    fflush(stdout);
    [lines addObject:line];
}

/// Returns a consumed MobileGestalt Caches scope handle, or a negative
/// GXMGTokenError code (GXMGTokenErrorNoGroup -41 when no usable signed
/// App Group exists). Caller releases a successful handle with
/// MGRelease. Route diagnostics from both backend layers are merged
/// into `info` and summarised into `lines`.
static int64_t MAAcquireToken(NSMutableArray<NSString *> *lines, NSMutableDictionary<NSString *, id> *info) {
    int64_t handle = [GXMGTokenAccess acquireForPath:kMGCaches];
    NSDictionary<NSString *, id> *diag = [GXMGTokenAccess diagnostics];
    for (NSString *key in diag) info[key] = diag[key];
    MLog(lines, @"unified cache (GestaltX backend): os=%@ route=%@ mode=%@ groups=%@",
         diag[@"os"] ?: @"-", diag[@"route"] ?: @"-", diag[@"mode"] ?: @"-",
         [diag[@"groups"] isKindOfClass:NSArray.class]
             ? [diag[@"groups"] componentsJoinedByString:@","] : @"-");
    if (diag[@"parentRoute"] || diag[@"parentHandle"]) {
        MLog(lines, @"parent grant channel=%@ handle=%@ tokenClass=%@",
             diag[@"parentRoute"] ?: @"-", diag[@"parentHandle"] ?: @"-",
             diag[@"parentTokenClass"] ?: @"-");
    }
    NSDictionary<NSString *, id> *hdDiag = [GXHotd0gAccess diagnostics];
    NSDictionary *lastGrant = [hdDiag[@"lastGrant"] isKindOfClass:NSDictionary.class]
        ? hdDiag[@"lastGrant"] : nil;
    if (lastGrant.count) {
        MLog(lines, @"access backend %@ lastGrant route=%@ provider=%@ handle=%@",
             [GXHotd0gAccess backendTag], lastGrant[@"route"] ?: @"-",
             lastGrant[@"provider"] ?: @"-", lastGrant[@"handle"] ?: @"-");
    }
    if (handle < 0) {
        info[@"errorCode"] = @(handle);
        info[@"error"] = [GXMGTokenAccess descriptionForError:handle];
        MLog(lines, @"MobileGestalt token acquisition failed: %@ (%lld)",
             info[@"error"], (long long)handle);
        return handle;
    }
    info[@"raceWin"] = @([diag[@"mode"] isEqualToString:@"race"]);
    info[@"legacyWin"] = @([diag[@"mode"] isEqualToString:@"legacy"] ||
                           [diag[@"mode"] isEqualToString:@"splork+legacy"]);
    MLog(lines, @"granted handle=%lld cachesWritable=%@",
         (long long)handle, diag[@"cachesWritable"] ?: @"-");
    return handle;
}

static void MGRelease(int64_t handle) {
    if (handle < 0) return;
    static int (*releaseFn)(int64_t);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        releaseFn = (int (*)(int64_t))dlsym(RTLD_DEFAULT, "sandbox_extension_release");
    });
    if (releaseFn) releaseFn(handle);
}

static NSData * _Nullable MGReadAllFD(int fd) {
    off_t size = lseek(fd, 0, SEEK_END);
    if (size < 0 || lseek(fd, 0, SEEK_SET) < 0) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)size];
    uint8_t *bytes = data.mutableBytes;
    size_t offset = 0;
    while (offset < (size_t)size) {
        ssize_t n = pread(fd, bytes + offset, (size_t)size - offset, (off_t)offset);
        if (n < 0) {
            if (errno == EINTR) continue;
            return nil;
        }
        if (n == 0) break;
        offset += (size_t)n;
    }
    data.length = offset;
    return data;
}

static BOOL MGPWriteAll(int fd, const void *buffer, size_t length) {
    const uint8_t *bytes = buffer;
    size_t offset = 0;
    while (offset < length) {
        ssize_t n = pwrite(fd, bytes + offset, length - offset, (off_t)offset);
        if (n < 0) {
            if (errno == EINTR) continue;
            return NO;
        }
        if (n == 0) return NO;
        offset += (size_t)n;
    }
    return YES;
}

static BOOL MGFullSync(int fd) {
    if (fcntl(fd, F_FULLFSYNC) == 0) return YES;
    return fsync(fd) == 0;
}

/// In-place write protocol for the MobileGestalt cache file
/// (persistence audit, line E, 2026-12-29): pwrite from offset 0,
/// ftruncate only a shorter tail, then F_FULLFSYNC (fsync
/// fallback). The file is opened WITHOUT O_TRUNC and is never
/// replaced by rename: a truncate-first window can leave a torn
/// cache, and swapping in a new file (new inode, changed owner)
/// can make the system discard the whole cache edit at the next
/// boot on iOS 27, reverting every staged change at once.
static BOOL MGInPlaceWrite(NSData *data) {
    int fd = open(kMGPlist.fileSystemRepresentation, O_WRONLY);
    if (fd < 0) return NO;
    BOOL ok = MGPWriteAll(fd, data.bytes, data.length);
    if (ok) {
        struct stat st;
        if (fstat(fd, &st) == 0 && (off_t)data.length < st.st_size) {
            ok = ftruncate(fd, (off_t)data.length) == 0;
        }
    }
    if (ok) ok = MGFullSync(fd);
    close(fd);
    return ok;
}

static NSString *MGBackupPath(void) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [documents stringByAppendingPathComponent:@"MGPoC-original.plist"];
}

static NSDictionary *MGFinish(NSMutableArray<NSString *> *lines, NSMutableDictionary<NSString *, id> *info, BOOL ok) {
    info[@"lines"] = [lines copy];
    info[@"ok"] = @(ok);
    return [info copy];
}

NSDictionary *hd_cache_read_info(void) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    int64_t handle = MAAcquireToken(lines, info);
    if (handle < 0) return MGFinish(lines, info, NO);
    NSData *data = [NSData dataWithContentsOfFile:kMGPlist];
    info[@"plistBytes"] = @(data.length ?: 0);
    MLog(lines, @"read MobileGestalt plist bytes=%lu", (unsigned long)data.length);
    if (data.length) {
        NSError *error = nil;
        id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error];
        if ([plist isKindOfClass:NSDictionary.class]) {
            NSDictionary *root = plist;
            NSDictionary *extra = [root[@"CacheExtra"] isKindOfClass:NSDictionary.class] ? root[@"CacheExtra"] : @{};
            info[@"cacheUUID"] = root[@"CacheUUID"] ?: @"";
            info[@"cacheExtraCount"] = @(extra.count);
            info[@"regionCode"] = extra[kMGRemoteKey] ?: @"";
            info[@"productType"] = extra[@"h9jDsbgj7xIVeIQ8S3/X3Q"] ?: @"";
            MLog(lines, @"CacheUUID=%@ CacheExtra=%lu region=%@ product=%@",
                 info[@"cacheUUID"], (unsigned long)extra.count, info[@"regionCode"], info[@"productType"]);
        } else {
            MLog(lines, @"plist parse failed: %@", error.localizedDescription ?: @"not a dictionary");
        }
    }
    MGRelease(handle);
    return MGFinish(lines, info, data.length > 0);
}

NSDictionary *hd_cache_rw_test(void) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    int64_t handle = MAAcquireToken(lines, info);
    if (handle < 0) return MGFinish(lines, info, NO);
    errno = 0;
    int fd = open(kMGPlist.fileSystemRepresentation, O_RDWR);
    info[@"openRW"] = @(fd >= 0 ? 0 : errno);
    MLog(lines, @"open MobileGestalt plist O_RDWR fd=%d errno=%d", fd, errno);
    BOOL rwOK = NO;
    if (fd >= 0) {
        NSData *original = MGReadAllFD(fd);
        info[@"origLen"] = @(original.length ?: 0);
        if (original.length) {
            BOOL w1 = MGPWriteAll(fd, original.bytes, original.length);
            if (w1) MGFullSync(fd);
            NSData *back1 = MGReadAllFD(fd);
            BOOL same = [back1 isEqualToData:original];
            NSMutableData *mutated = [original mutableCopy];
            ((uint8_t *)mutated.mutableBytes)[0] ^= 0x01;
            BOOL w2 = MGPWriteAll(fd, mutated.bytes, mutated.length);
            if (w2) MGFullSync(fd);
            NSData *back2 = MGReadAllFD(fd);
            BOOL changed = back2.length == original.length && back2.length > 0 &&
                           memcmp(back2.bytes, original.bytes, original.length) != 0;
            BOOL w3 = MGPWriteAll(fd, original.bytes, original.length);
            if (w3) MGFullSync(fd);
            NSData *back3 = MGReadAllFD(fd);
            BOOL restored = [back3 isEqualToData:original];
            info[@"writeSameOK"] = @(w1 && same);
            info[@"mutateOK"] = @(w2 && changed);
            info[@"restoreOK"] = @(w3 && restored);
            rwOK = (w1 && same && w2 && changed && w3 && restored);
            MLog(lines, @"rw writeSame=%d mutate=%d restore=%d", (w1 && same), (w2 && changed), (w3 && restored));
        }
        close(fd);
    }
    MGRelease(handle);
    return MGFinish(lines, info, rwOK);
}

NSDictionary *hd_cache_write_region(NSString *code) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    if (![code isKindOfClass:NSString.class] || !code.length) {
        MLog(lines, @"region code is empty");
        return MGFinish(lines, info, NO);
    }
    int64_t handle = MAAcquireToken(lines, info);
    if (handle < 0) return MGFinish(lines, info, NO);
    NSData *original = [NSData dataWithContentsOfFile:kMGPlist];
    if (!original.length) {
        MLog(lines, @"cannot read MobileGestalt plist");
        MGRelease(handle);
        return MGFinish(lines, info, NO);
    }
    NSString *backupPath = MGBackupPath();
    if (![NSFileManager.defaultManager fileExistsAtPath:backupPath]) {
        BOOL saved = [original writeToFile:backupPath options:NSDataWritingAtomic error:nil];
        MLog(lines, @"backup original (%lu bytes) -> %@ ok=%d", (unsigned long)original.length, backupPath, saved);
    }
    NSError *error = nil;
    id plist = [NSPropertyListSerialization propertyListWithData:original options:NSPropertyListMutableContainersAndLeaves format:NULL error:&error];
    if (![plist isKindOfClass:NSDictionary.class] ||
        ![((NSDictionary *)plist)[@"CacheExtra"] isKindOfClass:NSDictionary.class]) {
        MLog(lines, @"MobileGestalt plist has no CacheExtra dictionary: %@", error.localizedDescription ?: @"");
        MGRelease(handle);
        return MGFinish(lines, info, NO);
    }
    NSMutableDictionary *root = [plist mutableCopy];
    NSMutableDictionary *extra = [root[@"CacheExtra"] mutableCopy];
    extra[kMGRemoteKey] = code;
    root[@"CacheExtra"] = extra;
    NSData *updated = [NSPropertyListSerialization dataWithPropertyList:root
                                                                 format:NSPropertyListBinaryFormat_v1_0
                                                                options:0 error:&error];
    if (!updated.length) {
        MLog(lines, @"plist encode failed: %@", error.localizedDescription ?: @"");
        MGRelease(handle);
        return MGFinish(lines, info, NO);
    }
    MLog(lines, @"writing MobileGestalt plist in place (pwrite, no truncate, full sync)");
    BOOL wrote = MGInPlaceWrite(updated);
    BOOL verified = NO;
    if (wrote) {
        NSData *readback = [NSData dataWithContentsOfFile:kMGPlist];
        id check = readback.length ? [NSPropertyListSerialization propertyListWithData:readback options:NSPropertyListImmutable format:NULL error:nil] : nil;
        NSString *value = [check isKindOfClass:NSDictionary.class] &&
                          [((NSDictionary *)check)[@"CacheExtra"] isKindOfClass:NSDictionary.class]
                              ? ((NSDictionary *)check)[@"CacheExtra"][kMGRemoteKey] : nil;
        verified = [value isEqualToString:code];
        MLog(lines, @"write %lu bytes, readback region=%@ verified=%d", (unsigned long)updated.length, value ?: @"-", verified);
    }
    if (!verified) {
        MLog(lines, @"write failed; restoring original bytes");
        MGInPlaceWrite(original);
        MGRelease(handle);
        return MGFinish(lines, info, NO);
    }
    info[@"regionCode"] = code;
    MGRelease(handle);
    return MGFinish(lines, info, YES);
}

NSDictionary *hd_cache_restore_backup(void) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *info = [NSMutableDictionary dictionary];
    NSString *backupPath = MGBackupPath();
    NSData *original = [NSData dataWithContentsOfFile:backupPath];
    if (!original.length) {
        MLog(lines, @"no backup at %@", backupPath);
        return MGFinish(lines, info, NO);
    }
    int64_t handle = MAAcquireToken(lines, info);
    if (handle < 0) return MGFinish(lines, info, NO);
    MLog(lines, @"restore backup (%lu bytes) in place (pwrite, no truncate, full sync)", (unsigned long)original.length);
    BOOL wrote = MGInPlaceWrite(original);
    NSData *readback = [NSData dataWithContentsOfFile:kMGPlist];
    BOOL verified = wrote && [readback isEqualToData:original];
    MLog(lines, @"restore readback verified=%d", verified);
    MGRelease(handle);
    return MGFinish(lines, info, verified);
}
