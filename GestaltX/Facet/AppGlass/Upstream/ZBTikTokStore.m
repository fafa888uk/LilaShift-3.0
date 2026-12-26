//
//  ZBTikTokStore.m
//  直板也要玻璃 —— TikTok 液态玻璃（com.zhiliaoapp.musically）
//
//  写入模型移植自 GlassAssistant 2.0.0 / 2.1.0（ssdsl0126，GPL-3.0-or-later，基于 WCDuoGlass）
//  的 Sources/TikTokGlassStore.swift：
//    * 同一个 SQLite 事务内同步 groupData、persistDataKey 与 settings 三条记录；
//    * 同步 Documents/infra-filestorage/ab_chunk/regular 下的 chunk 与 __metadata；
//    * 归档支持 bplist00 与 ttzip 01 + Zstandard 双封装，仅改两个玻璃布尔键；
//    * 首次基线 + 每次事务备份，失败回滚并校验。
//  旧版本遗留的 Backups/TikTok/*.orig 备份仍可在没有新基线时用于还原清理。
//
//  ── LilaShift 移植注记（2026-12-26）──────────────────────────────
//  本文件移植自 GlassForSlabs v2.2（VincentGan260，GPL-3.0）的
//  Sources/ObjC/ZBTikTokStore.m，写入机制与上游逐项一致；为紫序
//  「抖音玻璃」所做的适配只有三处：
//    1. 目标 bundle ID 由 TikTok（com.zhiliaoapp.musically）改为
//       抖音（com.ss.iphone.ugc.Aweme）——两者共用同一套 Aweme
//       存储栈（同域、同表、同行键、同 ab_chunk 路径），紫序探查
//       已在抖音容器实证；
//    2. 备份目录名 TikTok 改为 Douyin，用户可见文案中的 TikTok
//       改为「抖音」；
//    3. 上游 ZBBackend / ZBStores 依赖改由本目录 ZBGlassCompat
//       适配层提供（接紫序既有 hd_* shim 与 Hotd0g 通道）。
//  其余代码（含错误域字符串 TikTokGlass）保持上游原样。
//
//  ── 抖音原生校正（2026-12-26）──────────────────────────────
//  依据 GlassAssistant（ssdsl0126/GlassAssistant，GPL-3.0，本文件
//  写入机制的源头项目）的真机迭代定案与紫序抖音原生调研
//  （douyin-native-opensource-20261226.md 第四节），对上游的
//  TikTok 口径作四项校正：
//    C1 键模型不变：仍只改各归档嵌套组
//       ttk_tabbar_liquid_glass_config 的 2 个布尔子键
//       （TikTokCodec 实现，本次未动）；
//    C2 落点按存在性同步：persistDataKey 必写必可解析（缺失
//       才停手）；groupData / settings / ab_chunk 缺失不再
//       整单拒绝，缺哪个跳哪个并在日志中注明；
//    C3 ab_chunk / __metadata 的 FvS1 解码与 sizes 状态机
//       沿用 TikTokCodec（与 GlassAssistant 源码一致），仅在
//       两个文件都在位时才进入状态机；
//    C4 groupData 补两个抖音特有状态：空占位（TYPE=0、
//       DATA=NULL）保持原样不回填；整行缺失同样跳过该行、
//       不造数据，并在日志与 inspect 结果中单列。
//

#import "ZBTikTokStore.h"
#import "ZBGlassCompat.h"
#import "TikTokCodec.h"
#import <sqlite3.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString *const kTTBundle = @"com.ss.iphone.ugc.Aweme";
static NSString *const kTTDBRel = @"Library/AWEStorage/UnifyStorage.sqlite";
static NSString *const kTTGroupKey = @"com.aweme.TTKLibraCommonManager.groupData";
static NSString *const kTTStartupKey = @"com.aweme.abtestManager.persistDataKey";
static NSString *const kTTChunkName = @"com.aweme.TTKLibraCommonManager.groupData.chunk";
static NSString *const kTTCacheRel = @"Documents/infra-filestorage/ab_chunk/regular/";
static NSString *const kTTBackupName = @"Douyin";
static NSString *const kTTABDomain = @"com.aweme.AWEStorage.foundation";
static NSString *const kTTRowKeyPersist = @"com.aweme.abtestManager.persistDataKey";
static NSString *const kTTRowKeySettings = @"aweme.snssdk.com.v1.settings";
static NSString *const kTTRowKeyLibraGroup = @"com.aweme.TTKLibraCommonManager.groupData";
static NSString *const kTTLibraChunkRel = @"Documents/infra-filestorage/ab_chunk/regular/com.aweme.TTKLibraCommonManager.groupData.chunk";
static NSString *const kTTLibraMetaRel = @"Documents/infra-filestorage/ab_chunk/regular/__metadata";
#define TT_SQLITE_TRANSIENT ((sqlite3_destructor_type)-1)

// ── 目标参数化（2026-12-26，TikTok 独立条目）──────────────────
// 本写路源头就是 GlassAssistant 的 TikTok 实现，抖音是改靶版。
// 同一套 Aweme 存储栈（UnifyStorage + Libra groupData）也适用
// 于 TikTok 本体（com.zhiliaoapp.musically），差异只有目标
// bundle、备份命名空间与文案里的应用名。三个公开入口在调用前
// 设定当前目标，进程内串行使用（AppGlass 页面以 busy 状态串
// 行化全部操作）；不设定时即上方常量定义的抖音目标。错误文
// 案统一经 TTError/TTSetError 漏斗，按当前目标名替换「抖音」。
static NSString *TTTargetBundle = nil;
static NSString *TTTargetBackup = nil;
static NSString *TTTargetName = nil;
static NSString *TTBundle(void) { return TTTargetBundle ?: kTTBundle; }
static NSString *TTBackup(void) { return TTTargetBackup ?: kTTBackupName; }
static NSString *TTName(void) { return TTTargetName ?: @"抖音"; }
static NSString *TTLocalize(NSString *message) {
    if (!message || !TTTargetName) return message;
    return [message stringByReplacingOccurrencesOfString:@"抖音" withString:TTTargetName];
}

typedef NS_ENUM(NSInteger, TTCacheMode) {
    TTCacheModeIndexed = 0,
    TTCacheModeCleared,
    TTCacheModeInconsistent,
    TTCacheModeAbsent
};

typedef NS_ENUM(NSInteger, TTOperation) {
    TTOperationSetEnabled = 0,
    TTOperationRestore
};

static NSError *TTError(NSString *message) {
    return [NSError errorWithDomain:@"TikTokGlass" code:1
                           userInfo:@{NSLocalizedDescriptionKey: TTLocalize(message) ?: @"抖音 操作失败"}];
}

static BOOL TTSetError(NSError **error, NSString *message) {
    if (error) *error = TTError(message);
    return NO;
}

/// nil 安全的数据相等判断（存在性同步后，多处比较要区分「两边都缺失」
/// 与「一边缺失」：两者都缺失算相等，一边缺失算不相等）。
static BOOL TTDataEqual(NSData *a, NSData *b) {
    if (a == b) return YES;
    if (!a || !b) return NO;
    return [a isEqualToData:b];
}

#pragma mark - 记录

@interface TTRecord : NSObject
@property (nonatomic) long long storageType;
@property (nonatomic, strong, nullable) NSData *data;
+ (instancetype)recordWithType:(long long)type data:(nullable NSData *)data;
@end

@implementation TTRecord
+ (instancetype)recordWithType:(long long)type data:(NSData *)data {
    TTRecord *r = [TTRecord new];
    r.storageType = type;
    r.data = data;
    return r;
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:TTRecord.class]) return NO;
    TTRecord *o = (TTRecord *)object;
    if (_storageType != o.storageType) return NO;
    if (_data == o.data) return YES;
    return _data && [_data isEqualToData:o.data];
}
@end

#pragma mark - SQLite

/// UNIFYTABLE 行的三态（C4）：有数据 / 空占位（TYPE=0、DATA=NULL）/ 整行缺失。
/// 后两态是抖音真机已见的正常形态，不是错误。
typedef NS_ENUM(NSInteger, TTRowState) {
    TTRowStateMissing = 0,
    TTRowStatePlaceholder,
    TTRowStateData
};

@interface TTDatabase : NSObject {
    sqlite3 *_handle;
}
- (nullable instancetype)initWithPath:(NSString *)path write:(BOOL)write error:(NSError **)error;
- (BOOL)exec:(NSString *)sql error:(NSError **)error;
- (nullable TTRecord *)recordForKey:(NSString *)key allowsPlaceholder:(BOOL)allowsPlaceholder error:(NSError **)error;
/// 按存在性读取：整行缺失时返回 nil 且不设 error，状态经 state 返回；
/// 空占位返回 data 为 nil 的记录；只有真正的数据库/类型异常才设 error。
- (nullable TTRecord *)optionalRecordForKey:(NSString *)key state:(TTRowState *)state error:(NSError **)error;
- (nullable NSData *)readStartupWithError:(NSError **)error;
- (nullable NSData *)readSettingsWithError:(NSError **)error;
- (BOOL)updateData:(NSData *)data key:(NSString *)key error:(NSError **)error;
- (BOOL)backupToURL:(NSURL *)url error:(NSError **)error;
@end

@implementation TTDatabase

- (instancetype)initWithPath:(NSString *)path write:(BOOL)write error:(NSError **)error {
    if (!(self = [super init])) return nil;
    int status = sqlite3_open_v2(path.fileSystemRepresentation, &_handle,
                                 write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, NULL);
    if (status != SQLITE_OK) {
        NSString *text = _handle ? [NSString stringWithUTF8String:sqlite3_errmsg(_handle)] : @"无法打开数据库";
        if (_handle) sqlite3_close(_handle);
        _handle = NULL;
        if (error) *error = TTError([@"抖音 数据库操作失败：" stringByAppendingString:text ?: @"未知错误"]);
        return nil;
    }
    sqlite3_busy_timeout(_handle, 1500);
    return self;
}

- (void)dealloc {
    if (_handle) sqlite3_close(_handle);
}

- (NSError *)failure {
    NSString *text = _handle ? [NSString stringWithUTF8String:sqlite3_errmsg(_handle)] : @"数据库已关闭";
    return TTError([@"抖音 数据库操作失败：" stringByAppendingString:text ?: @"未知错误"]);
}

- (BOOL)exec:(NSString *)sql error:(NSError **)error {
    if (sqlite3_exec(_handle, sql.UTF8String, NULL, NULL, NULL) != SQLITE_OK) {
        if (error) *error = [self failure];
        return NO;
    }
    return YES;
}

- (TTRecord *)recordForKey:(NSString *)key allowsPlaceholder:(BOOL)allowsPlaceholder error:(NSError **)error {
    sqlite3_stmt *stmt = NULL;
    NSString *sql = @"SELECT TYPE,DATA FROM UNIFYTABLE WHERE DOMAIN='com.aweme.AWEStorage.foundation' AND KEY=?";
    if (sqlite3_prepare_v2(_handle, sql.UTF8String, -1, &stmt, NULL) != SQLITE_OK) {
        if (error) *error = [self failure];
        return nil;
    }
    if (sqlite3_bind_text(stmt, 1, key.UTF8String, -1, TT_SQLITE_TRANSIENT) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        if (error) *error = [self failure];
        return nil;
    }
    int status = sqlite3_step(stmt);
    if (status == SQLITE_DONE) {
        sqlite3_finalize(stmt);
        if (error) {
            *error = TTError([NSString stringWithFormat:@"抖音 配置记录不存在（%@），请先启动 抖音 一次并完全退出。", key]);
        }
        return nil;
    }
    if (status != SQLITE_ROW) {
        sqlite3_finalize(stmt);
        if (error) *error = [self failure];
        return nil;
    }
    if (sqlite3_column_type(stmt, 0) != SQLITE_INTEGER) {
        sqlite3_finalize(stmt);
        if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录 TYPE 类型异常（%@），未修改。", key]);
        return nil;
    }
    long long storageType = sqlite3_column_int64(stmt, 0);
    int columnType = sqlite3_column_type(stmt, 1);
    NSData *data = nil;
    if (allowsPlaceholder && storageType == 0 && columnType == SQLITE_NULL) {
        // TikTok 可将 Libra 缓存迁移到 chunk，留下 TYPE=0、DATA=NULL 的占位记录。
        data = nil;
    } else if (columnType != SQLITE_BLOB) {
        sqlite3_finalize(stmt);
        if (error) {
            *error = TTError([NSString stringWithFormat:@"抖音 配置记录 DATA 类型异常（%@，TYPE=%lld，SQLite 类型=%d），未修改。",
                              key, storageType, columnType]);
        }
        return nil;
    } else {
        int count = sqlite3_column_bytes(stmt, 1);
        const void *bytes = sqlite3_column_blob(stmt, 1);
        if (count <= 0 || count > 64 * 1024 * 1024 || !bytes) {
            sqlite3_finalize(stmt);
            if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录为空或过大（%@），未修改。", key]);
            return nil;
        }
        data = [NSData dataWithBytes:bytes length:(NSUInteger)count];
    }
    int next = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    if (next == SQLITE_ROW) {
        if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录不唯一（%@），已停止操作。", key]);
        return nil;
    }
    if (next != SQLITE_DONE) {
        if (error) *error = [self failure];
        return nil;
    }
    return [TTRecord recordWithType:storageType data:data];
}

- (TTRecord *)optionalRecordForKey:(NSString *)key state:(TTRowState *)state error:(NSError **)error {
    if (state) *state = TTRowStateMissing;
    sqlite3_stmt *stmt = NULL;
    NSString *sql = @"SELECT TYPE,DATA FROM UNIFYTABLE WHERE DOMAIN='com.aweme.AWEStorage.foundation' AND KEY=?";
    if (sqlite3_prepare_v2(_handle, sql.UTF8String, -1, &stmt, NULL) != SQLITE_OK) {
        if (error) *error = [self failure];
        return nil;
    }
    if (sqlite3_bind_text(stmt, 1, key.UTF8String, -1, TT_SQLITE_TRANSIENT) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        if (error) *error = [self failure];
        return nil;
    }
    int status = sqlite3_step(stmt);
    if (status == SQLITE_DONE) {
        // 整行缺失（抖音真机已见）：不是错误，调用方按存在性跳过该行。
        sqlite3_finalize(stmt);
        return nil;
    }
    if (status != SQLITE_ROW) {
        sqlite3_finalize(stmt);
        if (error) *error = [self failure];
        return nil;
    }
    if (sqlite3_column_type(stmt, 0) != SQLITE_INTEGER) {
        sqlite3_finalize(stmt);
        if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录 TYPE 类型异常（%@），未修改。", key]);
        return nil;
    }
    long long storageType = sqlite3_column_int64(stmt, 0);
    int columnType = sqlite3_column_type(stmt, 1);
    NSData *data = nil;
    TTRowState rowState = TTRowStateData;
    if (storageType == 0 && columnType == SQLITE_NULL) {
        // 空占位（C4）：Libra 数据迁走后留下的 TYPE=0、DATA=NULL 记录，保持原样。
        rowState = TTRowStatePlaceholder;
    } else if (columnType != SQLITE_BLOB) {
        sqlite3_finalize(stmt);
        if (error) {
            *error = TTError([NSString stringWithFormat:@"抖音 配置记录 DATA 类型异常（%@，TYPE=%lld，SQLite 类型=%d），未修改。",
                              key, storageType, columnType]);
        }
        return nil;
    } else {
        int count = sqlite3_column_bytes(stmt, 1);
        const void *bytes = sqlite3_column_blob(stmt, 1);
        if (count <= 0 || count > 64 * 1024 * 1024 || !bytes) {
            sqlite3_finalize(stmt);
            if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录为空或过大（%@），未修改。", key]);
            return nil;
        }
        data = [NSData dataWithBytes:bytes length:(NSUInteger)count];
    }
    int next = sqlite3_step(stmt);
    sqlite3_finalize(stmt);
    if (next == SQLITE_ROW) {
        if (error) *error = TTError([NSString stringWithFormat:@"抖音 配置记录不唯一（%@），已停止操作。", key]);
        return nil;
    }
    if (next != SQLITE_DONE) {
        if (error) *error = [self failure];
        return nil;
    }
    if (state) *state = rowState;
    return [TTRecord recordWithType:storageType data:data];
}

- (NSData *)readStartupWithError:(NSError **)error {
    TTRecord *record = [self recordForKey:kTTStartupKey allowsPlaceholder:NO error:error];
    if (!record) return nil;
    if (!record.data.length) {
        if (error) *error = TTError(@"抖音 启动快照记录为空，未修改。");
        return nil;
    }
    return record.data;
}

- (NSData *)readSettingsWithError:(NSError **)error {
    TTRecord *record = [self recordForKey:kTTRowKeySettings allowsPlaceholder:NO error:error];
    if (!record) return nil;
    if (!record.data.length) {
        if (error) *error = TTError(@"抖音 设置缓存记录为空，未修改。");
        return nil;
    }
    return record.data;
}

- (BOOL)updateData:(NSData *)data key:(NSString *)key error:(NSError **)error {
    sqlite3_stmt *stmt = NULL;
    NSString *sql = @"UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN='com.aweme.AWEStorage.foundation' AND KEY=?2";
    if (sqlite3_prepare_v2(_handle, sql.UTF8String, -1, &stmt, NULL) != SQLITE_OK) {
        if (error) *error = [self failure];
        return NO;
    }
    int rc = sqlite3_bind_blob(stmt, 1, data.bytes, (int)data.length, TT_SQLITE_TRANSIENT);
    if (rc == SQLITE_OK) rc = sqlite3_bind_text(stmt, 2, key.UTF8String, -1, TT_SQLITE_TRANSIENT);
    if (rc != SQLITE_OK || sqlite3_step(stmt) != SQLITE_DONE || sqlite3_changes(_handle) != 1) {
        sqlite3_finalize(stmt);
        if (error) *error = [self failure];
        return NO;
    }
    sqlite3_finalize(stmt);
    return YES;
}

- (BOOL)backupToURL:(NSURL *)url error:(NSError **)error {
    sqlite3 *destination = NULL;
    int rc = sqlite3_open_v2(url.path.fileSystemRepresentation, &destination,
                             SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL);
    if (rc != SQLITE_OK) {
        if (destination) sqlite3_close(destination);
        if (error) *error = TTError(@"无法保存 抖音 数据库备份。");
        return NO;
    }
    sqlite3_backup *backup = sqlite3_backup_init(destination, "main", _handle, "main");
    if (!backup) {
        sqlite3_close(destination);
        if (error) *error = TTError(@"无法初始化 抖音 数据库备份。");
        return NO;
    }
    int step = sqlite3_backup_step(backup, -1);
    int finish = sqlite3_backup_finish(backup);
    sqlite3_close(destination);
    if (step != SQLITE_DONE || finish != SQLITE_OK) {
        if (error) *error = TTError(@"抖音 数据库备份未完成，未修改文件。");
        return NO;
    }
    return YES;
}

@end

#pragma mark - Store

@implementation ZBTikTokStore

#pragma mark 路径安全

+ (nullable NSString *)normalizedContainer:(NSString *)container error:(NSError **)error {
    if (![container isKindOfClass:NSString.class] || !container.length) {
        TTSetError(error, @"抖音 数据目录为空。");
        return nil;
    }
    if ([container rangeOfString:@"\0"].location != NSNotFound ||
        [[container componentsSeparatedByString:@"/"] containsObject:@".."]) {
        TTSetError(error, @"抖音 路径含非法跳转。");
        return nil;
    }
    NSString *root = [container stringByStandardizingPath];
    if ([root hasPrefix:@"/private/var/"]) root = [root substringFromIndex:8];
    NSString *own = [[NSHomeDirectory() stringByStandardizingPath] copy];
    if ([own hasPrefix:@"/private/var/"]) own = [own substringFromIndex:8];
    if ([root isEqualToString:own]) {
        TTSetError(error, @"已拒绝玻璃助手自身目录。");
        return nil;
    }
    NSString *prefix = @"/var/mobile/Containers/Data/Application/";
    if (![root hasPrefix:prefix] ||
        ![NSUUID.alloc initWithUUIDString:[root substringFromIndex:prefix.length]]) {
        TTSetError(error, @"抖音 数据目录不合法。");
        return nil;
    }
    return root;
}

/// 检查 root 下相对路径的每一级：目录为 S_IFDIR，末级（非 directory 时）为普通文件；拒绝符号链接。
+ (nullable NSString *)safePathUnderRoot:(NSString *)root relative:(NSString *)relative
                                directory:(BOOL)directory allowMissing:(BOOL)allowMissing
                                    error:(NSError **)error {
    NSArray<NSString *> *parts = [relative componentsSeparatedByString:@"/"];
    if ([parts containsObject:@".."] || [parts containsObject:@"."] || [parts containsObject:@""]) {
        TTSetError(error, @"抖音 文件路径无效。");
        return nil;
    }
    NSString *cursor = root;
    NSInteger lastIndex = (NSInteger)parts.count;
    for (NSInteger index = 0; index <= lastIndex; index++) {
        NSString *part = index == 0 ? @"" : parts[(NSUInteger)(index - 1)];
        if (part.length) cursor = [cursor stringByAppendingPathComponent:part];
        struct stat info;
        if (lstat(cursor.fileSystemRepresentation, &info) != 0) {
            if (allowMissing && index == lastIndex && errno == ENOENT) return cursor;
            if (error) *error = TTError([NSString stringWithFormat:@"抖音 文件不存在或路径含符号链接：%@", cursor]);
            return nil;
        }
        mode_t expected = (index == lastIndex && !directory) ? S_IFREG : S_IFDIR;
        if ((info.st_mode & S_IFMT) != expected) {
            if (error) *error = TTError([NSString stringWithFormat:@"抖音 文件不存在或路径含符号链接：%@", cursor]);
            return nil;
        }
    }
    return cursor;
}

+ (BOOL)checkAbsoluteTarget:(NSString *)target root:(NSString *)root error:(NSError **)error {
    if (![target hasPrefix:[root stringByAppendingString:@"/"]]) {
        TTSetError(error, @"抖音 文件路径越界。");
        return NO;
    }
    NSString *relative = [target substringFromIndex:root.length + 1];
    return [self safePathUnderRoot:root relative:relative directory:NO allowMissing:NO error:error] != nil;
}

+ (nullable NSData *)readFile:(NSString *)path maxSize:(NSUInteger)maxSize error:(NSError **)error {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        if (error) *error = TTError([@"无法读取 抖音 文件：" stringByAppendingString:path.lastPathComponent]);
        return nil;
    }
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[65536];
    BOOL failed = NO;
    for (;;) {
        ssize_t n = read(fd, buffer, sizeof(buffer));
        if (n < 0) {
            if (errno == EINTR) continue;
            failed = YES;
            break;
        }
        if (n == 0) break;
        if (data.length + (NSUInteger)n > maxSize) { failed = YES; break; }
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    close(fd);
    if (failed || data.length == 0 || data.length > maxSize) {
        if (error) *error = TTError(@"抖音 文件为空、过大或读取失败。");
        return nil;
    }
    return data;
}

+ (BOOL)writeData:(NSData *)data toPath:(NSString *)path attributes:(NSDictionary *)attributes error:(NSError **)error {
    if (![data writeToFile:path options:NSDataWritingAtomic error:error]) return NO;
    NSMutableDictionary *keep = [NSMutableDictionary dictionary];
    id perms = attributes[NSFilePosixPermissions];
    keep[NSFilePosixPermissions] = perms ?: @(0600);
    id protection = attributes[NSFileProtectionKey];
    if (protection) keep[NSFileProtectionKey] = protection;
    if (![[NSFileManager defaultManager] setAttributes:keep ofItemAtPath:path error:error]) return NO;
    return YES;
}

+ (BOOL)saveDataWithoutOverwriting:(NSData *)data toURL:(NSURL *)url error:(NSError **)error {
    if (![[NSFileManager defaultManager] createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                  withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    if (![data writeToURL:url options:NSDataWritingWithoutOverwriting error:error]) return NO;
    NSData *readback = [NSData dataWithContentsOfURL:url];
    if (![readback isEqualToData:data]) return TTSetError(error, @"抖音 备份回读失败。");
    return YES;
}

+ (BOOL)savePlist:(NSDictionary *)plist toURL:(NSURL *)url error:(NSError **)error {
    if (![[NSFileManager defaultManager] createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                  withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
                                                             format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:error];
    if (!data) return NO;
    if (![data writeToURL:url options:NSDataWritingAtomic error:error]) return NO;
    NSData *readback = [NSData dataWithContentsOfURL:url];
    if (![readback isEqualToData:data]) return TTSetError(error, @"抖音 备份回读失败。");
    return YES;
}

#pragma mark 容器 / 备份

+ (nullable NSString *)discoverContainerWithLog:(NSMutableString *)log error:(NSError **)error {
    NSString *raw = [ZBBackend.shared containerForBundle:TTBundle() log:log];
    if (!raw.length) {
        TTSetError(error, @"未找到 抖音，请先打开一次。");
        return nil;
    }
    return [self normalizedContainer:raw error:error];
}

+ (NSString *)backupDirectoryForRoot:(NSString *)root {
    return [ZBBackupDir(TTBackup()) stringByAppendingPathComponent:root.lastPathComponent];
}

+ (nullable NSDictionary *)baselineForRoot:(NSString *)root error:(NSError **)error {
    NSString *url = [[self backupDirectoryForRoot:root] stringByAppendingPathComponent:@"OriginalSettings.plist"];
    if (!ZBFileExists(url)) return nil;
    NSData *data = [NSData dataWithContentsOfFile:url];
    id parsed = data ? [NSPropertyListSerialization propertyListWithData:data
                                                                 options:NSPropertyListImmutable
                                                                  format:NULL error:error] : nil;
    if (![parsed isKindOfClass:NSDictionary.class]) {
        TTSetError(error, @"抖音 原始设置备份格式异常。");
        return nil;
    }
    NSDictionary *record = parsed;
    if (![record[@"container"] isEqual:root] || ![record[@"bundle"] isEqual:TTBundle()]) {
        TTSetError(error, @"抖音 备份与当前安装不匹配。");
        return nil;
    }
    if (record[@"blob"]) {
        if (![record[@"blob"] isKindOfClass:NSData.class] ||
            ![TikTokCodec blobState:record[@"blob"] error:error]) {
            TTSetError(error, @"抖音 原始 Libra 归档备份格式异常。");
            return nil;
        }
    } else {
        if (![record[@"groupPlaceholder"] isKindOfClass:NSNumber.class] || ![record[@"groupPlaceholder"] boolValue] ||
            ![record[@"startupBlob"] isKindOfClass:NSData.class]) {
            TTSetError(error, @"抖音 原始配置备份不完整。");
            return nil;
        }
    }
    // 辅助缓存按存在性存入基线（C2）：基线里没有 chunk/metadata 是合法的
    // （捕获基线时该机就没有 ab_chunk），只有存了的才校验格式。
    if (record[@"chunk"]) {
        if (![record[@"chunk"] isKindOfClass:NSData.class] ||
            ![TikTokCodec chunkObject:record[@"chunk"] error:error]) {
            TTSetError(error, @"抖音 辅助缓存备份格式异常。");
            return nil;
        }
    }
    if (record[@"metadata"]) {
        if (![record[@"metadata"] isKindOfClass:NSData.class] ||
            ![TikTokCodec chunkObject:record[@"metadata"] error:error]) {
            TTSetError(error, @"抖音 辅助缓存元数据备份格式异常。");
            return nil;
        }
    }
    if (record[@"startupBlob"]) {
        if (![record[@"startupBlob"] isKindOfClass:NSData.class] ||
            ![TikTokCodec blobState:record[@"startupBlob"] error:error]) {
            TTSetError(error, @"抖音 启动快照备份格式异常。");
            return nil;
        }
    }
    if (record[@"settingsBlob"]) {
        if (![record[@"settingsBlob"] isKindOfClass:NSData.class] ||
            ![TikTokCodec blobState:record[@"settingsBlob"] error:error]) {
            TTSetError(error, @"抖音 设置缓存备份格式异常。");
            return nil;
        }
    }
    return record;
}

+ (BOOL)cacheModeForMetadata:(NSDictionary *)metadata chunkSize:(NSUInteger)chunkSize
                       modeOut:(TTCacheMode *)modeOut
                         error:(NSError **)error {
    id sizesObj = metadata[@"sizes"];
    id value = [sizesObj isKindOfClass:NSDictionary.class] ? sizesObj[kTTChunkName] : nil;
    if (![value isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) {
        TTSetError(error, @"抖音 辅助缓存登记长度类型不受支持，未修改。");
        return NO;
    }
    NSNumber *number = value;
    double d = number.doubleValue;
    if (!isfinite(d) || d < 0 || d > 64.0 * 1024 * 1024 || d != (double)number.longLongValue) {
        TTSetError(error, @"抖音 辅助缓存登记长度类型不受支持，未修改。");
        return NO;
    }
    if (number.longLongValue == (long long)chunkSize) {
        if (modeOut) *modeOut = TTCacheModeIndexed;
        return YES;
    }
    // SE2 已验证零索引与有效归档并存，辅助文件保持原样。
    id status = metadata[@"status"];
    id keys = metadata[@"keys"];
    if (number.longLongValue == 0 &&
        [status isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)status) != CFBooleanGetTypeID() &&
        [status doubleValue] == 0 &&
        [keys isKindOfClass:NSArray.class] && [(NSArray *)keys count] == 0) {
        if (modeOut) *modeOut = TTCacheModeCleared;
        return YES;
    }
    if (modeOut) *modeOut = TTCacheModeInconsistent;
    return YES;
}

#pragma mark 访问包装

+ (BOOL)checkTikTokFilesUnderRoot:(NSString *)root error:(NSError **)error {
    // 数据库必在；ab_chunk 两个文件按存在性检查（C2）：缺失不拒绝，
    // 存在则必须通过路径安全检查（防符号链接替换）。
    if (![self safePathUnderRoot:root relative:kTTDBRel directory:NO allowMissing:NO error:error]) return NO;
    for (NSString *relative in @[[kTTCacheRel stringByAppendingString:kTTChunkName],
                                 [kTTCacheRel stringByAppendingString:@"__metadata"]]) {
        NSString *full = [root stringByAppendingPathComponent:relative];
        if (ZBFileExists(full)) {
            if (![self safePathUnderRoot:root relative:relative directory:NO allowMissing:NO error:error]) return NO;
        }
    }
    for (NSString *suffix in @[@"-wal", @"-shm", @"-journal"]) {
        NSString *relative = [kTTDBRel stringByAppendingString:suffix];
        NSString *full = [root stringByAppendingPathComponent:relative];
        if (ZBFileExists(full)) {
            if (![self safePathUnderRoot:root relative:relative directory:NO allowMissing:NO error:error]) return NO;
        }
    }
    return YES;
}

+ (nullable id)accessContainer:(NSString *)container error:(NSError **)error
                         block:(id _Nullable (^)(NSString *root, NSError **error))block {
    NSString *root = [self normalizedContainer:container error:error];
    if (!root) return nil;
    int64_t token = [ZBBackend.shared grantAccess:root];
    if (token < 0) {
        TTSetError(error, @"无法访问 抖音：请检查连接与签名设置");
        return nil;
    }
    if (![self checkTikTokFilesUnderRoot:root error:error]) return nil;
    return block(root, error);
}

#pragma mark 检查

+ (ZBResult *)ttInspectWithLog:(NSMutableString *)log {
    [log appendFormat:@"正在检查 %@ 配置（只读，不写入任何文件）…\n", TTName()];
    NSError *error = nil;
    NSString *container = [self discoverContainerWithLog:log error:&error];
    if (!container) return ZBRes(NO, error.localizedDescription, log, nil);
    [log appendFormat:@"容器：%@\n", container];

    NSError *opError = nil;
    id result = [self accessContainer:container error:&opError block:^id _Nullable(NSString *root, NSError **err) {
        NSString *dbPath = [root stringByAppendingPathComponent:kTTDBRel];
        TTDatabase *db = [[TTDatabase alloc] initWithPath:dbPath write:NO error:err];
        if (!db) return nil;
        // C2：persistDataKey 必在且必须可解析（GlassAssistant 1.6.2 定案：
        // 读端实际采用的就是启动快照）；缺失或解不开才停手。
        NSData *startupBlob = [db readStartupWithError:err];
        if (!startupBlob) return nil;
        NSDictionary *startup = [TikTokCodec blobState:startupBlob error:err];
        if (!startup) return nil;
        // C4：groupData 三态单列——完整归档才参与状态判定，空占位与
        // 整行缺失都以启动快照为准，不回填、不造数据。
        TTRowState groupState = TTRowStateMissing;
        TTRecord *groupRecord = [db optionalRecordForKey:kTTGroupKey state:&groupState error:err];
        if (err && *err) return nil;
        NSDictionary *state = startup;
        if (groupState == TTRowStateData) {
            state = [TikTokCodec blobState:groupRecord.data error:err];
            if (!state) return nil;
        }
        // settings 按存在性读取：缺失/空占位不参与一致性判定。
        TTRowState settingsState = TTRowStateMissing;
        TTRecord *settingsRecord = [db optionalRecordForKey:kTTRowKeySettings state:&settingsState error:err];
        if (err && *err) return nil;
        NSDictionary *settings = nil;
        if (settingsState == TTRowStateData) {
            settings = [TikTokCodec blobState:settingsRecord.data error:err];
            if (!settings) return nil;
        }
        NSString *chunkPath = [root stringByAppendingPathComponent:[kTTCacheRel stringByAppendingString:kTTChunkName]];
        NSString *metaPath = [root stringByAppendingPathComponent:[kTTCacheRel stringByAppendingString:@"__metadata"]];
        // ab_chunk 按存在性读取：两个文件都在才解码并跑 sizes 状态机（C3）。
        BOOL auxPresent = ZBFileExists(chunkPath) && ZBFileExists(metaPath);
        TTCacheMode mode = TTCacheModeAbsent;
        NSDictionary *auxiliary = nil;
        if (auxPresent) {
            NSData *chunkData = [self readFile:chunkPath maxSize:64 * 1024 * 1024 error:err];
            if (!chunkData) return nil;
            NSDictionary *chunk = [TikTokCodec chunkObject:chunkData error:err];
            if (!chunk) return nil;
            NSData *metaData = [self readFile:metaPath maxSize:64 * 1024 * 1024 error:err];
            if (!metaData) return nil;
            NSDictionary *metadata = [TikTokCodec chunkObject:metaData error:err];
            if (!metadata) return nil;
            auxiliary = [TikTokCodec configurationState:chunk error:err];
            if (!auxiliary) return nil;
            if (![self cacheModeForMetadata:metadata chunkSize:chunkData.length
                                    modeOut:&mode error:err]) return nil;
        }
        BOOL mainOn = [startup[@"main"] isKindOfClass:NSNumber.class] && [startup[@"main"] boolValue];
        BOOL nonOn = [startup[@"nonFullscreen"] isKindOfClass:NSNumber.class] && [startup[@"nonFullscreen"] boolValue];
        BOOL matches = [startup[@"main"] boolValue] == [state[@"main"] boolValue] &&
            [startup[@"nonFullscreen"] boolValue] == [state[@"nonFullscreen"] boolValue];
        if (settings) {
            matches = matches && [startup[@"main"] boolValue] == [settings[@"main"] boolValue] &&
                [startup[@"nonFullscreen"] boolValue] == [settings[@"nonFullscreen"] boolValue];
        }
        if (mode == TTCacheModeIndexed) {
            matches = matches && [auxiliary[@"main"] boolValue] == [state[@"main"] boolValue] &&
                [auxiliary[@"nonFullscreen"] boolValue] == [state[@"nonFullscreen"] boolValue];
        } else if (mode == TTCacheModeInconsistent) {
            matches = NO;
        }
        NSDictionary *saved = [self baselineForRoot:root error:err];
        if (err && *err) return nil;
        NSString *encoding = [startup[@"encoding"] isKindOfClass:NSString.class] ? startup[@"encoding"] : @"unknown";
        NSString *modeName = mode == TTCacheModeIndexed ? @"indexed" : (mode == TTCacheModeCleared ? @"cleared" : (mode == TTCacheModeAbsent ? @"absent" : @"inconsistent"));
        NSString *groupName = groupState == TTRowStateData ? @"完整归档" : (groupState == TTRowStatePlaceholder ? @"空占位 TYPE=0/DATA=NULL" : @"整行缺失");
        NSString *settingsText = settings
            ? [NSString stringWithFormat:@"main=%d nonFullscreen=%d", [settings[@"main"] boolValue], [settings[@"nonFullscreen"] boolValue]]
            : @"缺失（跳过）";
        [log appendFormat:@"启动快照：encoding=%@ main=%d nonFullscreen=%d；设置缓存：%@；辅助缓存：%@；groupData：%@\n",
         encoding, mainOn, nonOn, settingsText, modeName, groupName];
        return @{
            @"snapshot": @{
                @"container": root, @"encoding": encoding,
                @"main": @(mainOn), @"nonFullscreen": @(nonOn),
                @"enabled": @(mainOn && nonOn),
                @"cacheReady": @(matches), @"cacheMode": modeName,
                @"canRestore": @(saved != nil),
                @"usesStartupSnapshotOnly": @(groupState != TTRowStateData),
                @"groupRowState": groupState == TTRowStateData ? @"data" : (groupState == TTRowStatePlaceholder ? @"placeholder" : @"missing"),
                @"settingsPresent": @(settings != nil),
                @"auxPresent": @(auxPresent)
            }
        };
    }];
    if (!result) return ZBRes(NO, opError.localizedDescription ?: TTLocalize(@"抖音 检查失败"), log, nil);
    NSDictionary *snap = result[@"snapshot"];
    BOOL enabled = [snap[@"enabled"] boolValue];
    BOOL cacheReady = [snap[@"cacheReady"] boolValue];
    NSString *cacheMode = snap[@"cacheMode"] ?: @"unknown";
    NSString *message = enabled
        ? [NSString stringWithFormat:@"抖音 液态玻璃已开启（编码 %@，辅助缓存 %@）%@", snap[@"encoding"],
           cacheReady ? @"已同步" : @"待同步", cacheReady ? @"" : @"，可重新开启同步底栏配置"]
        : @"抖音 液态玻璃未开启";
    message = TTLocalize(message);
    if (!cacheReady && enabled && [cacheMode isEqualToString:@"inconsistent"]) {
        message = [message stringByAppendingString:@"；启动快照与辅助缓存不一致"];
    }
    return ZBRes(YES, message, log, @{
        @"enabled": @(enabled),
        @"container": snap[@"container"] ?: container,
        @"encoding": snap[@"encoding"] ?: @"unknown",
        @"cacheReady": @(cacheReady),
        @"cacheMode": cacheMode,
        @"canRestore": snap[@"canRestore"] ?: @NO,
        @"groupRowState": snap[@"groupRowState"] ?: @"unknown"
    });
}

#pragma mark 写入 / 恢复

+ (nullable NSString *)changeContainer:(NSString *)container operation:(TTOperation)operation
                               enabled:(BOOL)enabledValue log:(NSMutableString *)log
                                 error:(NSError **)error {
    __block NSString *resultMessage = nil;
    NSError *opError = nil;
    id result = [self accessContainer:container error:&opError block:^id _Nullable(NSString *root, NSError **err) {
        [self checkTikTokFilesUnderRoot:root error:err];
        if (err && *err) return nil;
        TTDatabase *db = [[TTDatabase alloc] initWithPath:[root stringByAppendingPathComponent:kTTDBRel]
                                                    write:YES error:err];
        if (!db) return nil;
        NSString *chunkPath = [root stringByAppendingPathComponent:[kTTCacheRel stringByAppendingString:kTTChunkName]];
        NSString *metaPath = [root stringByAppendingPathComponent:[kTTCacheRel stringByAppendingString:@"__metadata"]];
        // C2：ab_chunk 按存在性同步——两个文件都在才读入并进入 sizes 状态机，
        // 缺失整组跳过，不再像 TikTok 口径那样整单拒绝。
        BOOL auxPresent = ZBFileExists(chunkPath) && ZBFileExists(metaPath);
        NSArray<NSString *> *urls = auxPresent ? @[chunkPath, metaPath] : @[];
        NSMutableArray<NSData *> *originals = [NSMutableArray array];
        for (NSString *url in urls) {
            NSData *data = [self readFile:url maxSize:64 * 1024 * 1024 error:err];
            if (!data) return nil;
            [originals addObject:data];
        }
        // C2：persistDataKey 必在且必须可解析，缺失才停手（读端实际采用的记录）。
        NSData *startupBlob = [db readStartupWithError:err];
        if (!startupBlob) return nil;
        // C4：groupData 三态——完整归档才改；空占位保持原样不回填；
        // 整行缺失跳过该行、不造数据（不 INSERT 新行）。
        TTRowState groupState = TTRowStateMissing;
        TTRecord *groupRecord = [db optionalRecordForKey:kTTGroupKey state:&groupState error:err];
        if (err && *err) return nil;
        NSData *blob = groupState == TTRowStateData ? groupRecord.data : nil;
        // settings 按存在性同步：缺失或空占位跳过。
        TTRowState settingsState = TTRowStateMissing;
        TTRecord *settingsRecord = [db optionalRecordForKey:kTTRowKeySettings state:&settingsState error:err];
        if (err && *err) return nil;
        NSData *settingsBlob = settingsState == TTRowStateData ? settingsRecord.data : nil;
        NSDictionary *chunk = nil;
        NSDictionary *metadata = nil;
        TTCacheMode mode = TTCacheModeAbsent;
        if (auxPresent) {
            chunk = [TikTokCodec chunkObject:originals[0] error:err];
            if (!chunk) return nil;
            metadata = [TikTokCodec chunkObject:originals[1] error:err];
            if (!metadata) return nil;
            if (![self cacheModeForMetadata:metadata chunkSize:originals[0].length
                                    modeOut:&mode error:err]) return nil;
            if (mode == TTCacheModeInconsistent) {
                id sizes = metadata[@"sizes"];
                id registered = [sizes isKindOfClass:NSDictionary.class] ? sizes[kTTChunkName] : nil;
                id status = metadata[@"status"];
                id keys = metadata[@"keys"];
                NSUInteger keyCount = [keys isKindOfClass:NSArray.class] ? [(NSArray *)keys count] : 0;
                if (err) {
                    *err = TTError([NSString stringWithFormat:@"抖音 辅助缓存与元数据长度不匹配（登记 %@，实际 %lu，status=%@，keys=%lu），未修改。",
                                    registered ?: @"未知", (unsigned long)originals[0].length,
                                    status ?: @"无", (unsigned long)keyCount]);
                }
                return nil;
            }
        }
        [log appendFormat:@"落点：persistDataKey 在位；groupData %@；settings %@；ab_chunk %@\n",
         groupState == TTRowStateData ? @"完整归档" : (groupState == TTRowStatePlaceholder ? @"空占位（保持原样）" : @"整行缺失（跳过）"),
         settingsBlob ? @"在位" : @"缺失（跳过）",
         auxPresent ? (mode == TTCacheModeIndexed ? @"indexed（同步）" : @"cleared（只动数据库记录）") : @"缺失（跳过）"];
        NSDictionary *saved = [self baselineForRoot:root error:err];
        if (err && *err) return nil;
        BOOL restoring = operation == TTOperationRestore;
        if (restoring && !saved) {
            if (err) *err = TTError(@"当前 抖音 安装还没有原始设置备份。");
            return nil;
        }
        NSMutableDictionary *savedMut = saved ? [saved mutableCopy] : nil;
        // 旧版没有修改启动快照；首次手动操作时补存当前快照，保留旧的 Libra 基线。
        BOOL supplementBaseline = NO;
        if (savedMut && !savedMut[@"startupBlob"]) {
            savedMut[@"startupBlob"] = startupBlob;
            supplementBaseline = YES;
        }
        if (savedMut && !savedMut[@"settingsBlob"] && settingsBlob) {
            savedMut[@"settingsBlob"] = settingsBlob;
            supplementBaseline = YES;
        }
        // 空占位之后若由 抖音 重新生成归档，首次手动操作再补存该归档基线。
        if (savedMut && !savedMut[@"blob"] && blob) {
            savedMut[@"blob"] = blob;
            supplementBaseline = YES;
        }
        // 在停用状态下从未修改过辅助文件，首次重新登记后再捕获它的基线。
        if (mode == TTCacheModeIndexed && savedMut[@"auxiliaryManaged"] &&
            ![savedMut[@"auxiliaryManaged"] boolValue]) {
            savedMut[@"chunk"] = originals[0];
            savedMut[@"metadata"] = originals[1];
            savedMut[@"auxiliaryManaged"] = @YES;
            supplementBaseline = YES;
        }
        NSData *oldBlob = restoring ? savedMut[@"blob"] : nil;
        NSData *oldStartup = restoring ? savedMut[@"startupBlob"] : nil;
        NSData *oldSettings = restoring ? savedMut[@"settingsBlob"] : nil;
        NSData *newSettings = settingsBlob ? [TikTokCodec patchBlob:settingsBlob enabled:enabledValue
                                                             original:oldSettings error:err] : nil;
        if (settingsBlob && !newSettings) return nil;
        NSDictionary *oldChunk = nil;
        if (restoring && savedMut[@"chunk"]) {
            oldChunk = [TikTokCodec chunkObject:savedMut[@"chunk"] error:err];
            if (!oldChunk) return nil;
        }
        NSData *newBlob = blob ? [TikTokCodec patchBlob:blob enabled:enabledValue original:oldBlob error:err] : nil;
        if (blob && !newBlob) return nil;
        NSData *newStartup = [TikTokCodec patchBlob:startupBlob enabled:enabledValue original:oldStartup error:err];
        if (!newStartup) return nil;
        NSArray<NSData *> *outputs = originals;
        if (mode == TTCacheModeIndexed) {
            NSDictionary *patched = [TikTokCodec patchConfiguration:chunk enabled:enabledValue
                                                           original:oldChunk error:err];
            if (!patched) return nil;
            NSData *newChunk = [patched isEqual:chunk] ? originals[0] : [TikTokCodec encodeChunk:patched error:err];
            if (!newChunk) return nil;
            NSDictionary *oldSizes = metadata[@"sizes"];
            if (![oldSizes isKindOfClass:NSDictionary.class]) {
                if (err) *err = TTError(@"抖音 辅助缓存元数据缺少 sizes，未修改。");
                return nil;
            }
            NSMutableDictionary *sizes = [oldSizes mutableCopy];
            sizes[kTTChunkName] = @(newChunk.length);
            NSMutableDictionary *newMetadata = [metadata mutableCopy];
            newMetadata[@"sizes"] = sizes;
            NSData *newMeta = [newMetadata isEqual:metadata] ? originals[1] : [TikTokCodec encodeChunk:newMetadata error:err];
            if (!newMeta) return nil;
            outputs = @[newChunk, newMeta];
        }
        NSString *base = [self backupDirectoryForRoot:root];
        NSString *transaction = [base stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (![[NSFileManager defaultManager] createDirectoryAtPath:transaction
                                      withIntermediateDirectories:YES attributes:nil error:err]) return nil;
        // SQLite 官方备份 API 包含 WAL 中已提交的数据，不移动或删除 WAL/SHM。
        if (![db backupToURL:[NSURL fileURLWithPath:[transaction stringByAppendingPathComponent:@"UnifyStorage.sqlite"]]
                       error:err]) return nil;
        NSMutableDictionary *record = [NSMutableDictionary dictionary];
        record[@"container"] = root;
        record[@"bundle"] = TTBundle();
        record[@"groupPlaceholder"] = @(blob == nil);
        record[@"groupRowMissing"] = @(groupState == TTRowStateMissing);
        record[@"startupBlob"] = startupBlob;
        if (settingsBlob) record[@"settingsBlob"] = settingsBlob;
        if (auxPresent) {
            record[@"chunk"] = originals[0];
            record[@"metadata"] = originals[1];
        }
        record[@"auxiliaryManaged"] = @(mode == TTCacheModeIndexed);
        if (blob) record[@"blob"] = blob;
        NSData *recordData = [NSPropertyListSerialization dataWithPropertyList:record
                                                                        format:NSPropertyListBinaryFormat_v1_0
                                                                       options:0 error:err];
        if (!recordData) return nil;
        NSURL *beforeURL = [NSURL fileURLWithPath:[transaction stringByAppendingPathComponent:@"Before.plist"]];
        if (![self saveDataWithoutOverwriting:recordData toURL:beforeURL error:err]) return nil;
        NSURL *baselineURL = [NSURL fileURLWithPath:[base stringByAppendingPathComponent:@"OriginalSettings.plist"]];
        if (!saved) {
            if (![self saveDataWithoutOverwriting:recordData toURL:baselineURL error:err]) return nil;
        } else if (supplementBaseline) {
            if (![self savePlist:savedMut toURL:baselineURL error:err]) return nil;
        }
        NSMutableDictionary *journal = [NSMutableDictionary dictionaryWithDictionary:@{
            @"pending": @YES, @"container": root, @"bundle": TTBundle(), @"date": NSDate.date
        }];
        NSURL *journalURL = [NSURL fileURLWithPath:[transaction stringByAppendingPathComponent:@"Transaction.plist"]];
        BOOL (^saveJournal)(NSError **) = ^BOOL(NSError **journalError) {
            NSData *data = [NSPropertyListSerialization dataWithPropertyList:journal
                                                                       format:NSPropertyListBinaryFormat_v1_0
                                                                      options:0 error:journalError];
            if (!data) return NO;
            if (![data writeToURL:journalURL options:NSDataWritingAtomic error:journalError]) return NO;
            if (![[NSData dataWithContentsOfURL:journalURL] isEqualToData:data]) {
                if (journalError) *journalError = TTError(@"事务记录回读失败。");
                return NO;
            }
            return YES;
        };
        if (!saveJournal(err)) return nil;
        NSMutableArray<NSDictionary *> *attributes = [NSMutableArray array];
        for (NSString *url in urls) {
            NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:url error:err];
            if (!attrs) return nil;
            [attributes addObject:attrs];
        }
        if (![db exec:@"BEGIN IMMEDIATE" error:err]) return nil;
        NSMutableArray<NSNumber *> *written = [NSMutableArray array];
        NSError *failure = nil;
        BOOL ok = YES;
        // 写前核对：数据库在位记录与辅助文件均需与刚读取时一致
        // （缺失/占位状态也要一致，防止操作期间 抖音 侧重建了行）。
        TTRowState recheckGroupState = TTRowStateMissing;
        TTRecord *recheckGroup = [db optionalRecordForKey:kTTGroupKey state:&recheckGroupState error:&failure];
        NSData *recheckStartup = [db readStartupWithError:&failure];
        TTRowState recheckSettingsState = TTRowStateMissing;
        TTRecord *recheckSettings = [db optionalRecordForKey:kTTRowKeySettings state:&recheckSettingsState error:&failure];
        NSData *recheckGroupData = recheckGroupState == TTRowStateData ? recheckGroup.data : nil;
        NSData *recheckSettingsData = recheckSettingsState == TTRowStateData ? recheckSettings.data : nil;
        NSMutableArray<NSData *> *recheckFiles = [NSMutableArray array];
        if (failure || !recheckStartup || ![recheckStartup isEqualToData:startupBlob] ||
            recheckGroupState != groupState || !TTDataEqual(recheckGroupData, blob) ||
            recheckSettingsState != settingsState || !TTDataEqual(recheckSettingsData, settingsBlob)) {
            ok = NO;
            if (!failure) failure = TTError(@"抖音 配置发生变化，请完全退出后重试。");
        }
        for (NSUInteger i = 0; ok && i < urls.count; i++) {
            NSData *data = [self readFile:urls[i] maxSize:64 * 1024 * 1024 error:&failure];
            if (!data || ![data isEqualToData:originals[i]]) {
                ok = NO;
                if (!failure) failure = TTError(@"抖音 配置发生变化，请完全退出后重试。");
                break;
            }
            [recheckFiles addObject:data];
        }
        if (ok) {
            for (NSUInteger index = 0; index < urls.count; index++) {
                if ([outputs[index] isEqualToData:originals[index]]) continue;
                if (![self checkAbsoluteTarget:urls[index] root:root error:&failure]) { ok = NO; break; }
                [written addObject:@(index)];
                if (![self writeData:outputs[index] toPath:urls[index] attributes:attributes[index] error:&failure]) { ok = NO; break; }
                NSData *check = [self readFile:urls[index] maxSize:64 * 1024 * 1024 error:&failure];
                if (!check || ![check isEqualToData:outputs[index]]) {
                    ok = NO;
                    if (!failure) failure = TTError(@"抖音 辅助缓存回读失败。");
                    break;
                }
            }
        }
        if (ok && newBlob && ![newBlob isEqualToData:blob]) {
            if (![db updateData:newBlob key:kTTGroupKey error:&failure]) ok = NO;
        }
        if (ok && ![newStartup isEqualToData:startupBlob]) {
            if (![db updateData:newStartup key:kTTStartupKey error:&failure]) ok = NO;
        }
        if (ok && settingsBlob && newSettings && ![newSettings isEqualToData:settingsBlob]) {
            if (![db updateData:newSettings key:kTTRowKeySettings error:&failure]) ok = NO;
        }
        if (ok) {
            TTRowState verifyGroupState = TTRowStateMissing;
            TTRecord *actualGroup = [db optionalRecordForKey:kTTGroupKey state:&verifyGroupState error:&failure];
            NSData *actualStartup = [db readStartupWithError:&failure];
            TTRowState verifySettingsState = TTRowStateMissing;
            TTRecord *actualSettings = [db optionalRecordForKey:kTTRowKeySettings state:&verifySettingsState error:&failure];
            NSData *actualGroupData = verifyGroupState == TTRowStateData ? actualGroup.data : nil;
            NSData *actualSettingsData = verifySettingsState == TTRowStateData ? actualSettings.data : nil;
            NSData *expectedGroupData = newBlob ?: blob;
            NSData *expectedSettingsData = settingsBlob ? (newSettings ?: settingsBlob) : nil;
            if (failure ||
                verifyGroupState != groupState || !TTDataEqual(actualGroupData, expectedGroupData) ||
                !actualStartup || ![actualStartup isEqualToData:newStartup] ||
                verifySettingsState != settingsState || !TTDataEqual(actualSettingsData, expectedSettingsData)) {
                ok = NO;
                if (!failure) failure = TTError(@"抖音 数据库回读失败。");
            }
        }
        if (ok) {
            if (![db exec:@"COMMIT" error:&failure]) ok = NO;
        }
        if (!ok) {
            NSString *failureText = failure.localizedDescription ?: @"抖音 写入失败";
            BOOL rollbackOK = YES;
            if (![db exec:@"ROLLBACK" error:nil]) rollbackOK = NO;
            TTRowState rbGroupState = TTRowStateMissing;
            TTRecord *g2 = [db optionalRecordForKey:kTTGroupKey state:&rbGroupState error:nil];
            NSData *s2 = [db readStartupWithError:nil];
            TTRowState rbSettingsState = TTRowStateMissing;
            TTRecord *set2 = [db optionalRecordForKey:kTTRowKeySettings state:&rbSettingsState error:nil];
            NSData *g2Data = rbGroupState == TTRowStateData ? g2.data : nil;
            NSData *set2Data = rbSettingsState == TTRowStateData ? set2.data : nil;
            if (rbGroupState != groupState || !TTDataEqual(g2Data, blob) ||
                !s2 || ![s2 isEqualToData:startupBlob] ||
                rbSettingsState != settingsState || !TTDataEqual(set2Data, settingsBlob)) rollbackOK = NO;
            for (NSNumber *num in [written reverseObjectEnumerator]) {
                NSUInteger index = num.unsignedIntegerValue;
                NSError *rbError = nil;
                if (![self checkAbsoluteTarget:urls[index] root:root error:&rbError] ||
                    ![self writeData:originals[index] toPath:urls[index] attributes:attributes[index] error:&rbError]) {
                    rollbackOK = NO;
                    continue;
                }
                NSData *check = [self readFile:urls[index] maxSize:64 * 1024 * 1024 error:&rbError];
                if (!check || ![check isEqualToData:originals[index]]) rollbackOK = NO;
            }
            journal[@"pending"] = @(!rollbackOK);
            journal[@"rolledBack"] = @(rollbackOK);
            saveJournal(nil);
            if (err) {
                *err = TTError([failureText stringByAppendingString:
                                rollbackOK ? @"。本次修改已回滚。" : [@"。部分回滚失败，备份位于：" stringByAppendingString:transaction]]);
            }
            return nil;
        }
        journal[@"pending"] = @NO;
        saveJournal(nil);
        if (restoring) resultMessage = TTLocalize(@"已恢复 抖音 原始开关，请重新启动 抖音。");
        else if (enabledValue) resultMessage = TTLocalize(@"已按在位落点同步液态玻璃配置，请重新启动 抖音。");
        else resultMessage = TTLocalize(@"已关闭液态玻璃底栏，请重新启动 抖音。");
        return @YES;
    }];
    if (!result) {
        if (error) *error = opError ?: TTError(@"抖音 操作失败");
        return nil;
    }
    [log appendFormat:@"%@\n", resultMessage];
    return resultMessage;
}

+ (ZBResult *)ttSetEnabled:(BOOL)enabled log:(NSMutableString *)log {
    [log appendFormat:enabled ? @"正在开启 %@ 液态玻璃…\n" : @"正在关闭 %@ 液态玻璃…\n", TTName()];
    NSError *error = nil;
    NSString *container = [self discoverContainerWithLog:log error:&error];
    if (!container) return ZBRes(NO, error.localizedDescription, log, nil);
    [log appendFormat:@"容器：%@\n", container];
    NSString *message = [self changeContainer:container operation:TTOperationSetEnabled
                                      enabled:enabled log:log error:&error];
    if (!message) return ZBRes(NO, error.localizedDescription, log, @{@"enabled": @NO});
    ZBResult *check = [self ttInspectWithLog:log];
    if (check.ok) {
        return ZBRes(YES, message, log, check.info);
    }
    return ZBRes(YES, [message stringByAppendingFormat:@"\n配置已写入，但重新检测失败：%@", check.message],
                 log, @{@"enabled": @(enabled)});
}

+ (ZBResult *)ttRestoreLog:(NSMutableString *)log {
    [log appendFormat:@"正在恢复 %@ 原始配置…\n", TTName()];
    NSError *error = nil;
    NSString *container = [self discoverContainerWithLog:log error:&error];
    if (container) {
        NSString *baseline = [[self backupDirectoryForRoot:container] stringByAppendingPathComponent:@"OriginalSettings.plist"];
        if (ZBFileExists(baseline)) {
            NSString *message = [self changeContainer:container operation:TTOperationRestore
                                              enabled:NO log:log error:&error];
            if (!message) return ZBRes(NO, error.localizedDescription, log, @{@"enabled": @YES});
            ZBResult *check = [self ttInspectWithLog:log];
            if (check.ok) return ZBRes(YES, message, log, check.info);
            return ZBRes(YES, [message stringByAppendingFormat:@"\n配置已恢复，但重新检测失败：%@", check.message],
                         log, @{@"enabled": @NO});
        }
    }
    if ([self hasLegacyBackupFiles]) return [self legacyRestoreLog:log];
    return ZBRes(NO, TTLocalize(@"当前 抖音 安装还没有原始设置备份。"), log, @{@"enabled": @NO});
}

#pragma mark - 旧版备份清理（整行还原）

+ (BOOL)hasLegacyBackupFiles {
    NSArray *names = @[@"ab_persistDataKey.orig", @"ab_settings.orig", @"libra_groupData_sqlite.orig",
                       @"libra_groupData.chunk.orig", @"libra_metadata.orig"];
    for (NSString *n in names) {
        if (ZBFileExists([ZBBackupDir(TTBackup()) stringByAppendingPathComponent:n])) return YES;
    }
    NSString *manifest = [ZBBackupDir(TTBackup()) stringByAppendingPathComponent:@"manifest.plist"];
    NSArray *items = [NSArray arrayWithContentsOfFile:manifest];
    return items.count > 0;
}

+ (NSString *)manifestPath {
    return [ZBBackupDir(TTBackup()) stringByAppendingPathComponent:@"manifest.plist"];
}

+ (BOOL)hasABMarkers {
    return [self hasLegacyBackupFiles];
}

/// 旧版清理使用：把一段数据写回 TikTok 的 AWEStorage 统一存储（UnifyStorage.sqlite 的 UNIFYTABLE 行）。
+ (BOOL)writeBlob:(NSData *)blob rowKey:(NSString *)rowKey backupName:(NSString *)backupName
        container:(NSString *)container log:(NSMutableString *)log errorOut:(NSString **)errOut {
    if (!blob.length) { if (errOut) *errOut = @"待写入数据为空"; return NO; }
    ZBBackend *be = [ZBBackend shared];
    NSString *storageDir = [container stringByAppendingPathComponent:@"Library/AWEStorage"];
    NSString *dbPath = [storageDir stringByAppendingPathComponent:@"UnifyStorage.sqlite"];
    [be grantAccess:storageDir];
    [be grantAccess:dbPath];
    [be grantAccess:[dbPath stringByAppendingString:@"-wal"]];
    [be grantAccess:[dbPath stringByAppendingString:@"-shm"]];
    if (!ZBFileExists(dbPath)) { if (errOut) *errOut = @"未找到 UnifyStorage.sqlite"; return NO; }
    NSString *backupPath = [ZBBackupDir(TTBackup()) stringByAppendingPathComponent:backupName];
    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE, NULL);
    if (rc != SQLITE_OK || !db) {
        NSString *msg = [NSString stringWithFormat:@"打开 UnifyStorage.sqlite 失败 rc=%d %s", rc, db ? sqlite3_errmsg(db) : "null"];
        [log appendFormat:@"AB[%@]: %@\n", rowKey, msg];
        if (errOut) *errOut = msg;
        if (db) sqlite3_close(db);
        return NO;
    }
    sqlite3_busy_timeout(db, 3000);
    NSData *cur = nil;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2", -1, &st, NULL) == SQLITE_OK) {
        sqlite3_bind_text(st, 1, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
        if (sqlite3_step(st) == SQLITE_ROW) {
            const void *b = sqlite3_column_blob(st, 0);
            int n = sqlite3_column_bytes(st, 0);
            if (b && n > 0) cur = [NSData dataWithBytes:b length:(NSUInteger)n];
        }
        sqlite3_finalize(st);
    }
    if (!cur.length) {
        NSString *msg = [NSString stringWithFormat:@"UnifyStorage 中未找到行 %@", rowKey];
        [log appendFormat:@"AB[%@]: %@ (%s)\n", rowKey, msg, sqlite3_errmsg(db)];
        if (errOut) *errOut = msg;
        sqlite3_close(db);
        return NO;
    }
    [log appendFormat:@"AB[%@]: 当前数据 %lu 字节，待写入 %lu 字节\n", rowKey,
     (unsigned long)cur.length, (unsigned long)blob.length];
    if (!ZBFileExists(backupPath)) [cur writeToFile:backupPath atomically:YES];
    BOOL wrote = NO;
    sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
    rc = sqlite3_prepare_v2(db, "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3", -1, &st, NULL);
    if (rc == SQLITE_OK) {
        sqlite3_bind_blob(st, 1, blob.bytes, (int)blob.length, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 3, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
        rc = sqlite3_step(st);
        sqlite3_finalize(st);
        if (rc == SQLITE_DONE && sqlite3_changes(db) > 0) {
            if (sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK) wrote = YES;
        }
    }
    if (!wrote) sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL);
    BOOL verified = NO;
    if (wrote) {
        NSData *back = nil;
        if (sqlite3_prepare_v2(db, "SELECT DATA FROM UNIFYTABLE WHERE DOMAIN=?1 AND KEY=?2", -1, &st, NULL) == SQLITE_OK) {
            sqlite3_bind_text(st, 1, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
            sqlite3_bind_text(st, 2, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
            if (sqlite3_step(st) == SQLITE_ROW) {
                const void *b = sqlite3_column_blob(st, 0);
                int n = sqlite3_column_bytes(st, 0);
                if (b && n > 0) back = [NSData dataWithBytes:b length:(NSUInteger)n];
            }
            sqlite3_finalize(st);
        }
        verified = back && [back isEqualToData:blob];
        if (verified) {
            sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE)", NULL, NULL, NULL);
            [log appendFormat:@"AB[%@]: 写入并回读校验成功\n", rowKey];
        } else {
            sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
            if (sqlite3_prepare_v2(db, "UPDATE UNIFYTABLE SET DATA=?1 WHERE DOMAIN=?2 AND KEY=?3", -1, &st, NULL) == SQLITE_OK) {
                sqlite3_bind_blob(st, 1, cur.bytes, (int)cur.length, TT_SQLITE_TRANSIENT);
                sqlite3_bind_text(st, 2, kTTABDomain.UTF8String, -1, TT_SQLITE_TRANSIENT);
                sqlite3_bind_text(st, 3, rowKey.UTF8String, -1, TT_SQLITE_TRANSIENT);
                sqlite3_step(st);
                sqlite3_finalize(st);
            }
            sqlite3_exec(db, "COMMIT", NULL, NULL, NULL);
        }
    }
    sqlite3_close(db);
    if (!verified && errOut) *errOut = wrote ? [NSString stringWithFormat:@"%@ 回读校验失败", rowKey]
                                              : [NSString stringWithFormat:@"%@ 写入失败", rowKey];
    return verified;
}

+ (ZBResult *)legacyRestoreLog:(NSMutableString *)log {
    ZBBackend *be = [ZBBackend shared];
    NSString *container = [be containerForBundle:TTBundle() log:log];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *backupDir = ZBBackupDir(TTBackup());
    NSArray *manifest = [NSArray arrayWithContentsOfFile:[self manifestPath]];
    if (!manifest.count) manifest = @[];
    BOOL hasAny = (manifest.count > 0);
    NSUInteger failCount = 0, restoredCount = 0;
    NSArray *rowJobs = @[
        @[@"ab_persistDataKey.orig", kTTRowKeyPersist],
        @[@"ab_settings.orig", kTTRowKeySettings],
        @[@"libra_groupData_sqlite.orig", kTTRowKeyLibraGroup],
    ];
    for (NSArray *job in rowJobs) {
        NSString *key = job[1], *bkName = job[0];
        NSString *bk = [backupDir stringByAppendingPathComponent:bkName];
        if (!ZBFileExists(bk)) continue;
        hasAny = YES;
        NSData *orig = [NSData dataWithContentsOfFile:bk];
        if (!orig.length) { failCount++; [log appendFormat:@"%@: 备份为空\n", key]; continue; }
        if (!container) { failCount++; [log appendFormat:@"%@: 未找到 %@ 容器\n", key, TTName()]; continue; }
        NSString *err = nil;
        if ([self writeBlob:orig rowKey:key backupName:bkName container:container log:log errorOut:&err]) {
            [fm removeItemAtPath:bk error:nil];
            restoredCount++;
            [log appendFormat:@"AB[%@]: 已恢复原始行数据\n", key];
        } else {
            failCount++;
            [log appendFormat:@"AB[%@]: 恢复失败 %@\n", key, err ?: @"?"];
        }
    }
    NSArray *chunkJobs = @[
        @[kTTLibraChunkRel, @"libra_groupData.chunk.orig", @"Libra groupData 块"],
        @[kTTLibraMetaRel, @"libra_metadata.orig", @"Libra metadata"],
    ];
    for (NSArray *job in chunkJobs) {
        NSString *rel = job[0], *bkName = job[1], *label = job[2];
        NSString *bk = [backupDir stringByAppendingPathComponent:bkName];
        if (!ZBFileExists(bk)) continue;
        hasAny = YES;
        NSData *orig = [NSData dataWithContentsOfFile:bk];
        NSString *dst = container ? [container stringByAppendingPathComponent:rel] : nil;
        if (!orig.length || !dst) { failCount++; [log appendFormat:@"%@: 备份或容器缺失\n", label]; continue; }
        [be grantAccess:[dst stringByDeletingLastPathComponent]];
        BOOL ok = ZBWritePreserve(dst, orig, nil);
        BOOL verify = ok && [ZBReadData(dst, nil) isEqualToData:orig];
        if (verify) {
            [fm removeItemAtPath:bk error:nil];
            restoredCount++;
            [log appendFormat:@"%@: 已恢复\n", label];
        } else {
            failCount++;
            [log appendFormat:@"%@: 恢复失败\n", label];
        }
    }
    for (NSDictionary *m in manifest) {
        hasAny = YES;
        NSString *rel = m[@"rel"];
        NSString *bkName = [m[@"backup"] lastPathComponent];
        NSString *bk = bkName.length ? [backupDir stringByAppendingPathComponent:bkName] : nil;
        NSData *orig = bk ? [NSData dataWithContentsOfFile:bk] : nil;
        if (!orig.length) { failCount++; [log appendFormat:@"%@: 备份缺失\n", rel]; continue; }
        NSString *dst = container ? [container stringByAppendingPathComponent:rel] : nil;
        if (!dst) { failCount++; [log appendFormat:@"%@: 未找到容器\n", rel]; continue; }
        [be grantAccess:[dst stringByDeletingLastPathComponent]];
        BOOL ok = ZBWritePreserve(dst, orig, nil);
        BOOL verify = ok && [ZBReadData(dst, nil) isEqualToData:orig];
        if (verify) {
            restoredCount++;
            [fm removeItemAtPath:bk error:nil];
            [log appendFormat:@"%@: 已恢复\n", rel];
        } else {
            failCount++;
            [log appendFormat:@"%@: 恢复失败\n", rel];
        }
    }
    if (!hasAny) return ZBRes(NO, TTLocalize(@"尚未保存 抖音 原始配置备份"), log, @{@"enabled": @NO});
    if (failCount) return ZBRes(NO, TTLocalize(@"抖音 原始配置恢复未完全成功"), log, @{@"enabled": @YES});
    [fm removeItemAtPath:[self manifestPath] error:nil];
    return ZBRes(YES, TTLocalize(@"已恢复 抖音 原始配置，请完全退出 抖音 后重新打开"), log, @{@"enabled": @NO, @"restored": @(restoredCount)});
}

#pragma mark 公开入口（目标设定）

+ (void)ttSetTargetBundle:(NSString *)bundle backupName:(NSString *)backup displayName:(NSString *)name {
    TTTargetBundle = bundle;
    TTTargetBackup = backup;
    TTTargetName = name;
}

+ (ZBResult *)inspectWithLog:(NSMutableString *)log {
    [self ttSetTargetBundle:nil backupName:nil displayName:nil];
    return [self ttInspectWithLog:log];
}

+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log {
    [self ttSetTargetBundle:nil backupName:nil displayName:nil];
    return [self ttSetEnabled:enabled log:log];
}

+ (ZBResult *)restoreLog:(NSMutableString *)log {
    [self ttSetTargetBundle:nil backupName:nil displayName:nil];
    return [self ttRestoreLog:log];
}

+ (ZBResult *)inspectForBundle:(NSString *)bundle backupName:(NSString *)backup
                   displayName:(NSString *)name log:(NSMutableString *)log {
    [self ttSetTargetBundle:bundle backupName:backup displayName:name];
    return [self ttInspectWithLog:log];
}

+ (ZBResult *)setEnabled:(BOOL)enabled forBundle:(NSString *)bundle backupName:(NSString *)backup
             displayName:(NSString *)name log:(NSMutableString *)log {
    [self ttSetTargetBundle:bundle backupName:backup displayName:name];
    return [self ttSetEnabled:enabled log:log];
}

+ (ZBResult *)restoreForBundle:(NSString *)bundle backupName:(NSString *)backup
                   displayName:(NSString *)name log:(NSMutableString *)log {
    [self ttSetTargetBundle:bundle backupName:backup displayName:name];
    return [self ttRestoreLog:log];
}

@end
