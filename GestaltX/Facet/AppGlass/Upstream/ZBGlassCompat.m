// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ZBGlassCompat.m
//  LilaShift adaptation layer (2026-12-26) — see ZBGlassCompat.h.
//
//  Provenance, function by function:
//  - ZBResult / ZBRes / ZBErrText / ZBMD5Hex / ZBSHA256Hex /
//    ZBBackupDir / ZBWritePreserve: carried over verbatim from
//    GlassForSlabs v2.2 Sources/ObjC/ZBStoreCommon.m
//    (VincentGan260, GPL-3.0).
//  - ZBReadData / ZBWriteData / ZBFileExists / ZBSetFrozen /
//    ZBNormalizePath: carried over verbatim from GlassForSlabs
//    v2.2 Sources/ObjC/ZBBackend.m (ZBNormalizePath is upstream's
//    ZBNorm under its public name).
//  - ZBWriteDataAtomic / ZBIsDirectory / ZBIsFrozen: implemented
//    to the semantics declared in upstream ZBBackend.h.
//  - ZBBackend (container discovery + grant): LilaShift-written
//    adapter over Facet's Hotd0gShim (hd_grant_path) — upstream's
//    hybrid hotd0g/worse_query backend is NOT ported; LilaShift
//    already owns an equivalent access channel.
//  - Container discovery (2026-12-26 alignment pass): tries the
//    LSApplicationProxy route first (one of upstream ZBBackend's
//    four routes), then falls back to the container-tree scan
//    with upstream's 20-second budget. The container_query and
//    inode-scan routes remain unported.
//  - Channel migration (60000027): the header above was only
//    half true — the adapter never actually called the owned
//    GXCustomizationAccess channel, it only used hd_grant_path.
//    On iOS 27.0.1 with bound-bundle signing the shim grant is
//    refused (EPERM) while the GX lease channel works (proven
//    on device by the Swift-side stores), so grantAccess now
//    tries the GX lease first and containerForBundle tries
//    GX resolveDataContainer (cache / inventory hint / inode
//    scan with identity verification) before the LS-proxy and
//    root-walk routes.
//  - ZBDebugLog: upstream appends to Documents/zb_debug.log; here
//    it is a no-op — the ported stores surface their diagnostics
//    through the caller-provided log string instead.
//

#import "ZBGlassCompat.h"
#import "../../Access/Hotd0gShim.h"
#import "../../../GXCustomizationAccess.h"
#import "../../../worse_query.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

#pragma mark - 调试日志

void ZBDebugLog(NSString *fmt, ...) {
    (void)fmt;
}

#pragma mark - 结果与公共工具（上游 ZBStoreCommon.m 原样）

@implementation ZBResult
- (NSString *)description {
    return [NSString stringWithFormat:@"<ZBResult ok=%d msg=%@>", self.ok, self.message];
}
@end

ZBResult *ZBRes(BOOL ok, NSString *message, NSString *log, NSDictionary *info) {
    ZBResult *r = [ZBResult new];
    r.ok = ok;
    r.message = message ?: @"";
    r.log = log ?: @"";
    r.info = info ?: @{};
    return r;
}

NSDictionary *ZBResDict(BOOL ok, NSString *message, NSString *log, NSDictionary *info) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (info) [out addEntriesFromDictionary:info];
    out[@"ok"] = @(ok);
    out[@"message"] = message ?: @"";
    out[@"log"] = log ? [log copy] : @"";
    return out;
}

NSDictionary *ZBFailDict(NSString *message) {
    return @{@"ok": @NO, @"message": message ?: @"操作失败", @"log": @""};
}

NSString *ZBIdentity(NSString *root) {
    return [root hasPrefix:@"/private/var/"] ? [root substringFromIndex:8] : root;
}

NSDictionary *ZBDiscover(NSString *bundleIdentifier) {
    NSMutableString *log = [NSMutableString string];
    NSString *root = [ZBBackend.shared containerForBundle:bundleIdentifier log:log];
    return @{@"ok": @(root.length > 0), @"container": root ?: @"",
             @"diagnostic": [log copy]};
}

// blzs GPWithContainer/GPNormalizeContainer 等价物：只接受
// Data/Application 下的 UUID 容器路径，授权走 ZBBackend。
static NSString *ZBNormalizeContainer(NSString *root) {
    if (!root.length) return nil;
    root = ZBNormalizePath(root);
    if ([root hasSuffix:@"/"]) root = [root substringToIndex:root.length - 1];
    for (NSString *prefix in @[@"/private/var/mobile/Containers/Data/Application/",
                                @"/var/mobile/Containers/Data/Application/",
                                @"/private/var/containers/Data/Application/",
                                @"/var/containers/Data/Application/"]) {
        if (![root hasPrefix:prefix]) continue;
        NSString *uuid = [root substringFromIndex:prefix.length];
        if (uuid.length == 36 && [[NSUUID alloc] initWithUUIDString:uuid]) {
            return ZBNormalizePath(root);
        }
    }
    return nil;
}

NSDictionary *ZBWithContainer(NSString *container, NSString *appName,
                              NSDictionary *(^operation)(NSString *root)) {
    NSString *root = ZBNormalizeContainer(container);
    if (!root) {
        return ZBFailDict([NSString stringWithFormat:@"%@数据容器路径无效", appName]);
    }
    int64_t token = [ZBBackend.shared grantAccess:root];
    if (token < 0) {
        return ZBFailDict([NSString stringWithFormat:
            @"未取得%@文件访问权限。请检查签名设置或重新导入令牌后重试。", appName]);
    }
    @try { return operation(root); }
    @finally { [ZBBackend.shared releaseAccess:token]; }
}

NSString *ZBErrText(NSError *err) {
    if (!err) return @"";
    return err.localizedDescription ?: err.description ?: @"未知错误";
}

NSString *ZBMD5Hex(NSData *data) {
    unsigned char d[CC_MD5_DIGEST_LENGTH] = {0};
    CC_MD5(data.bytes, (CC_LONG)data.length, d);
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", d[i]];
    return s;
}

NSString *ZBSHA256Hex(NSData *data) {
    unsigned char d[CC_SHA256_DIGEST_LENGTH] = {0};
    CC_SHA256(data.bytes, (CC_LONG)data.length, d);
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", d[i]];
    return s;
}

NSString *ZBBackupDir(NSString *name) {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *dir = [[docs stringByAppendingPathComponent:@"Backups"] stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

BOOL ZBWritePreserve(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNormalizePath(path);
    struct stat st;
    BOOL had = (lstat(p.fileSystemRepresentation, &st) == 0);
    if (had && ((st.st_flags & (UF_IMMUTABLE | SF_IMMUTABLE)) || !(st.st_mode & 0222))) {
        ZBSetFrozen(p, NO);
        if (lstat(p.fileSystemRepresentation, &st) != 0) return NO;
    }
    mode_t mode = had ? (st.st_mode & 0777) : 0644;
    if ((mode & 0222) == 0) mode |= 0200;
    // 目标文件若是别的 UID 所有（防御性判断，iOS 上同为用户 mobile），rename 会把属主换成
    // 本 App，目标 App 之后可能写不了自己的文件；此时就地截断写入，保留 inode/属主/权限。
    if (had && st.st_uid != geteuid()) {
        if (ZBWriteData(p, data, err)) {
            chmod(p.fileSystemRepresentation, mode);
            return YES;
        }
        return NO;
    }
    NSString *tmp = [[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".%@.zbtmp", p.lastPathComponent]];
    int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode);
    if (fd >= 0) {
        const uint8_t *ptr = data.bytes; NSUInteger rem = data.length; BOOL ok = YES;
        while (rem > 0) {
            ssize_t w = write(fd, ptr, rem);
            if (w < 0) { if (errno == EINTR) continue; ok = NO; break; }
            ptr += w; rem -= (NSUInteger)w;
        }
        if (ok) fsync(fd);
        close(fd);
        // 显式 chmod，避免受 umask 影响而丢失原权限位。
        if (ok) chmod(tmp.fileSystemRepresentation, mode);
        if (ok && rename(tmp.fileSystemRepresentation, p.fileSystemRepresentation) == 0) return YES;
        unlink(tmp.fileSystemRepresentation);
    }
    return ZBWriteData(p, data, err);
}

#pragma mark - 文件辅助（上游 ZBBackend.m 原样）

static NSString *ZBNorm(NSString *path) {
    if (![path isKindOfClass:NSString.class] || path.length == 0) return @"";
    if ([path isEqualToString:@"/var"]) return @"/private/var";
    if ([path hasPrefix:@"/var/"]) return [@"/private" stringByAppendingString:path];
    return path;
}

NSString *ZBNormalizePath(NSString *path) { return ZBNorm(path); }

NSData *ZBReadData(NSString *path, NSError **err) {
    int fd = open(ZBNorm(path).fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
        return nil;
    }
    struct stat st;
    if (fstat(fd, &st) != 0) { close(fd); return nil; }
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)MAX(st.st_size, 0)];
    uint8_t *buf = data.mutableBytes;
    NSUInteger want = data.length, got = 0;
    while (got < want) {
        ssize_t n = read(fd, buf + got, want - got);
        if (n <= 0) break;
        got += (NSUInteger)n;
    }
    close(fd);
    data.length = got;
    return data;
}

BOOL ZBWriteData(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNorm(path);
    int fd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) {
        if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t w = write(fd, bytes, remaining);
        if (w < 0) {
            if (errno == EINTR) continue;
            close(fd);
            if (err) *err = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSLocalizedDescriptionKey: @(strerror(errno))}];
            return NO;
        }
        bytes += w; remaining -= (NSUInteger)w;
    }
    fsync(fd);
    close(fd);
    return YES;
}

BOOL ZBWriteDataAtomic(NSString *path, NSData *data, NSError **err) {
    NSString *p = ZBNorm(path);
    NSString *tmp = [[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".%@.zbtmp", p.lastPathComponent]];
    if (!ZBWriteData(tmp, data, err)) return NO;
    if (rename(tmp.fileSystemRepresentation, p.fileSystemRepresentation) == 0) return YES;
    unlink(tmp.fileSystemRepresentation);
    return ZBWriteData(p, data, err);
}

BOOL ZBFileExists(NSString *path) {
    struct stat st;
    return lstat(ZBNorm(path).fileSystemRepresentation, &st) == 0;
}

BOOL ZBIsDirectory(NSString *path) {
    struct stat st;
    return lstat(ZBNorm(path).fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
}

BOOL ZBIsFrozen(NSString *path) {
    struct stat st;
    return lstat(ZBNorm(path).fileSystemRepresentation, &st) == 0 && (st.st_flags & UF_IMMUTABLE) != 0;
}

BOOL ZBSetFrozen(NSString *path, BOOL frozen) {
    NSString *p = ZBNorm(path);
    struct stat st;
    if (lstat(p.fileSystemRepresentation, &st) != 0) return NO;
    // 只用 UF_IMMUTABLE（与上游注释一致）。SF_IMMUTABLE 普通 App 无法清除，会导致之后还原失败、开关关不掉。
    if (frozen) {
        // 只清写位，保留原权限的其余比特（不再硬编码 0444）。
        chmod(p.fileSystemRepresentation, st.st_mode & ~0222);
        int rc = chflags(p.fileSystemRepresentation, UF_IMMUTABLE);
        if (rc != 0) {
            int fd = open(p.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
            if (fd >= 0) { fchflags(fd, UF_IMMUTABLE); close(fd); }
        }
        lstat(p.fileSystemRepresentation, &st);
        BOOL ok = (st.st_flags & UF_IMMUTABLE) != 0;
        ZBDebugLog(@"freeze path=%@ ok=%d mode=%o flags=%u", p, ok, (unsigned)(st.st_mode & 0777), (unsigned)st.st_flags);
        return ok;
    } else {
        // 先清 UF_IMMUTABLE，再恢复写权限
        int rc = chflags(p.fileSystemRepresentation, 0);
        if (rc != 0) {
            int fd = open(p.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
            if (fd >= 0) { fchflags(fd, 0); close(fd); }
        }
        // 只补所有者写位，保留原权限的其余比特（不再硬编码 0644）。
        chmod(p.fileSystemRepresentation, (st.st_mode & 0777) | 0200);
        lstat(p.fileSystemRepresentation, &st);
        BOOL ok = (st.st_flags & UF_IMMUTABLE) == 0 && (st.st_mode & 0222) != 0;
        ZBDebugLog(@"unfreeze path=%@ ok=%d mode=%o flags=%u", p, ok, (unsigned)(st.st_mode & 0777), (unsigned)st.st_flags);
        return ok;
    }
}

NSString *ZBTimestamp(void) {
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd-HHmmss";
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [df stringFromDate:[NSDate date]];
}

#pragma mark - ZBBackend（LilaShift 适配实现）

@implementation ZBBackend {
    NSMutableDictionary<NSString *, NSString *> *_containerCache;
}

+ (instancetype)shared {
    static ZBBackend *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [ZBBackend new]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _containerCache = [NSMutableDictionary dictionary];
    }
    return self;
}

- (int64_t)grantAccess:(NSString *)path {
    if (!path.length) return -1;
    // GX 租约通道优先（60000027 通道迁移）：acquirePath 是全
    // App 共用的四路分发（令牌覆盖／MG 令牌／用户所选路线／
    // 自动 hotd0g→worse_query），Swift 侧 store 在真机上已
    // 证明此通道可用；ZB 此前只用 hd_grant_path，在 iOS
    // 27.0.1 绑定包名签名下被 EPERM 拒（京东真机回报）。
    // 成功时返回 GX 句柄本身作 token，releaseAccess 据此
    // 释放；shim 成功仍返回 0（进程内持有，无逐次释放）。
    int64_t lease = [GXCustomizationAccess acquirePath:path];
    if (lease >= 0) return lease;
    NSDictionary *r = hd_grant_path(path);
    if ([r[@"ok"] boolValue]) return 0;
    // shim 报告失败但路径已可访问（已被导入令牌覆盖、或本进程
    // 已持有覆盖该路径的扩展）时按成功处理——与 Swift 侧
    // Hotd0g.grant 在 catch 里的 isAccessibleDirectory 回退一致。
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return -1;
    if (S_ISDIR(st.st_mode)) {
        return [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil] ? 0 : -1;
    }
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    close(fd);
    return 0;
}

- (void)releaseAccess:(int64_t)handle {
    // GX 句柄（>0）经 worse_query_release 释放——与
    // GXCustomizationAccess 自身 acquire/release 的配对方式
    // 一致；令牌哨兵句柄在 worse_query_release 内部自动忽略。
    // 0 是 shim／直通成功，扩展在进程内持有，无逐次释放语义。
    // GX 句柄恰为 0 时跳过释放，等同进程内持有，无害。
    if (handle > 0) worse_query_release(handle);
}

- (nullable NSString *)fastContainerForBundle:(NSString *)bundleID log:(NSMutableString *)log {
    return [self containerForBundle:bundleID log:log];
}

/// 上游 ZBBackend 的 LSApplicationProxy 路（四路之二）：经
/// LSApplicationWorkspace 直接问系统要数据容器，命中时免去整树
/// 扫描。私有类只经运行时查找，不链接私有框架；返回的路径仍
/// 须过 MCMMetadataIdentifier 核对才采信（元数据缺失时不否决，
/// 与上游「先授权容器根再读元数据」的口径一致：先授权再读）。
- (nullable NSString *)lsContainerForBundle:(NSString *)bundleID {
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsClass) return nil;
        SEL wsSel = NSSelectorFromString(@"defaultWorkspace");
        if (![wsClass respondsToSelector:wsSel]) return nil;
        id ws = [wsClass performSelector:wsSel];
        SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (!ws || ![ws respondsToSelector:proxySel]) return nil;
        id proxy = [ws performSelector:proxySel withObject:bundleID];
        SEL urlSel = NSSelectorFromString(@"dataContainerURL");
        if (!proxy || ![proxy respondsToSelector:urlSel]) return nil;
        NSURL *url = [proxy performSelector:urlSel];
        NSString *path = url.path;
        if (!path.length) return nil;
        if ([self grantAccess:path] < 0) return nil;
        NSString *metaPath = [path stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSData *metaData = [NSData dataWithContentsOfFile:metaPath];
        id meta = metaData ? [NSPropertyListSerialization propertyListWithData:metaData
                                                                        options:NSPropertyListImmutable
                                                                         format:NULL error:nil] : nil;
        if ([meta isKindOfClass:NSDictionary.class] &&
            ![meta[@"MCMMetadataIdentifier"] isEqual:bundleID]) return nil;
        return path;
    } @catch (NSException *e) {
        return nil;
    }
}

- (nullable NSString *)containerForBundle:(NSString *)bundleID log:(NSMutableString *)log {
    NSString *cached = _containerCache[bundleID];
    if (cached.length) {
        struct stat st;
        if (lstat(cached.fileSystemRepresentation, &st) == 0) return cached;
        [_containerCache removeObjectForKey:bundleID];
    }
    // GX 通用解析优先（60000027 通道迁移）：缓存／清单提示／
    // inode 扫描＋租约身份核对，全程不依赖 LS 代理与根目录
    // 遍历——后两者在受限客户端＋新系统上都可能失效。
    NSString *gx = [GXCustomizationAccess resolveDataContainerForIdentifier:bundleID];
    if (gx.length) {
        _containerCache[bundleID] = gx;
        return gx;
    }
    NSString *fast = [self lsContainerForBundle:bundleID];
    if (fast.length) {
        _containerCache[bundleID] = fast;
        return fast;
    }
    NSString *root = @"/var/mobile/Containers/Data/Application";
    if ([self grantAccess:root] < 0) {
        [log appendString:@"容器根目录授权失败\n"];
        return nil;
    }
    NSArray<NSString *> *entries = [[NSFileManager defaultManager]
                                    contentsOfDirectoryAtPath:root error:nil];
    if (!entries) {
        [log appendString:@"容器根目录不可读\n"];
        return nil;
    }
    // 与上游 inode 扫描同一量级的时间预算，避免容器数量大时
    // 单次定位长时间阻塞页面。
    NSDate *scanDeadline = [NSDate dateWithTimeIntervalSinceNow:20];
    for (NSString *entry in entries) {
        if ([scanDeadline timeIntervalSinceNow] < 0) {
            [log appendString:@"容器扫描超过 20 秒预算，已停止\n"];
            break;
        }
        if (![NSUUID.alloc initWithUUIDString:entry]) continue;
        NSString *container = [root stringByAppendingPathComponent:entry];
        int64_t token = [self grantAccess:container];
        if (token < 0) continue;
        NSString *metaPath = [container stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSData *metaData = [NSData dataWithContentsOfFile:metaPath];
        if (!metaData) { [self releaseAccess:token]; continue; }
        id meta = [NSPropertyListSerialization propertyListWithData:metaData
                                                            options:NSPropertyListImmutable
                                                             format:NULL error:nil];
        if (![meta isKindOfClass:NSDictionary.class]) { [self releaseAccess:token]; continue; }
        BOOL match = [meta[@"MCMMetadataIdentifier"] isEqual:bundleID];
        [self releaseAccess:token];
        if (match) {
            _containerCache[bundleID] = container;
            return container;
        }
    }
    [log appendFormat:@"未找到 %@ 的数据容器\n", bundleID];
    return nil;
}

@end
