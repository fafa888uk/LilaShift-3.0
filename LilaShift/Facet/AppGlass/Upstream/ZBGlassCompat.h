// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ZBGlassCompat.h
//  LilaShift adaptation layer (2026-12-26) for the GlassForSlabs
//  stores ported into LilaShift/Facet/AppGlass/Upstream/.
//
//  Upstream (GlassForSlabs v2.2, VincentGan260, GPL-3.0) splits its
//  shared helpers across ZBStores.h / ZBStoreCommon.m (ZBResult,
//  ZBRes, ZBBackupDir, ZBWritePreserve, hashes) and ZBBackend.h /
//  ZBBackend.m (ZBReadData / ZBWriteData / ZBFileExists /
//  ZBSetFrozen / ZBNormalizePath and the ZBBackend container +
//  grant service). This header declares exactly the subset the
//  ported stores use, with upstream's signatures and semantics;
//  the implementations in ZBGlassCompat.m are upstream's functions
//  carried over verbatim where they are self-contained, and a
//  from-scratch ZBBackend whose container discovery (metadata
//  scan) and grant (hd_grant_path from Facet's Hotd0gShim, the
//  same shim family upstream's own ZBStoreCommon imports) plug
//  into LilaShift's existing access channel instead of upstream's
//  hotd0g/worse_query hybrid backend.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 结果（上游 ZBStores.h）

@interface ZBResult : NSObject
@property (nonatomic) BOOL ok;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSString *log;
@property (nonatomic, copy) NSDictionary *info;
@end

ZBResult *ZBRes(BOOL ok, NSString *message, NSString *log, NSDictionary *_Nullable info);

/// 字典形态结果（blzs GlassPortCommon 的 GPResult/GPFailure
/// 等价物，供 ZBDPStore/ZBJDStore 这类以 NSDictionary 返回的
/// 移植件使用）：{ok, message, log, ...info}。
NSDictionary *ZBResDict(BOOL ok, NSString *message, NSString *_Nullable log,
                        NSDictionary *_Nullable info);
NSDictionary *ZBFailDict(NSString *message);

/// 容器身份串（去掉 /private 前缀）。
NSString *ZBIdentity(NSString *root);

/// 按 Bundle ID 定位数据容器：{ok, container, diagnostic}
/// （blzs GPDiscover 等价物，走本适配层的 ZBBackend 定位）。
NSDictionary *ZBDiscover(NSString *bundleIdentifier);

/// 校验容器路径并申请授权后执行 operation（blzs GPWithContainer
/// 等价物）：路径必须是 Data/Application 下的 UUID 容器。
NSDictionary *ZBWithContainer(NSString *container, NSString *appName,
                              NSDictionary *(^operation)(NSString *root));

/// 各类错误文本映射（共享少量辅助）。
NSString *ZBErrText(NSError *_Nullable err);

/// 十六进制 MD5 / SHA256。
NSString *ZBMD5Hex(NSData *data);
NSString *ZBSHA256Hex(NSData *data);

/// 备份根目录（App 沙盒 Documents/Backups/<name>）。
NSString *ZBBackupDir(NSString *name);

/// 原子写 + 可选保留原文件属性。
BOOL ZBWritePreserve(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);

#pragma mark - 后端（上游 ZBBackend.h 的子集）

void ZBDebugLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

@interface ZBBackend : NSObject

+ (instancetype)shared;

/// 申请沙盒访问（>= 0 成功；-1 失败）。LilaShift 适配：走 Facet
/// Hotd0gShim 的 hd_grant_path；shim 报告失败但路径已可访问
/// （例如已被导入令牌覆盖）时同样视为成功，与 Swift 侧
/// Hotd0g.grant 的回退判定一致。
- (int64_t)grantAccess:(NSString *)path;

/// 释放授权句柄。上游后端按句柄管理扩展；LilaShift 的 shim 扩展
/// 在进程内持有、无逐次释放语义，此处为空操作（保留接口对齐）。
- (void)releaseAccess:(int64_t)handle;

/// 定位目标 App 的 Data 容器。LilaShift 适配：grant 容器根后逐个
/// 读 .com.apple.mobile_container_manager.metadata.plist 按
/// MCMMetadataIdentifier 匹配（与紫序 AppGlassStore 的元数据
/// 匹配口径一致），不做 inode 全盘扫描。
- (nullable NSString *)containerForBundle:(NSString *)bundleID log:(NSMutableString *_Nullable)log;
/// 只尝试快速通道（本适配层中与 containerForBundle 相同）。
- (nullable NSString *)fastContainerForBundle:(NSString *)bundleID log:(NSMutableString *_Nullable)log;

@end

#pragma mark - 文件辅助（上游 ZBBackend.h）

NSData *_Nullable ZBReadData(NSString *path, NSError *_Nullable *_Nullable err);
BOOL ZBWriteData(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);
/// 原子写：先写同目录临时文件再 rename，失败回退直接覆盖。
BOOL ZBWriteDataAtomic(NSString *path, NSData *data, NSError *_Nullable *_Nullable err);
BOOL ZBFileExists(NSString *path);
BOOL ZBIsDirectory(NSString *path);
/// 冻结/解冻：只用 UF_IMMUTABLE + 写权限位（与上游注释一致）。
BOOL ZBSetFrozen(NSString *path, BOOL frozen);
BOOL ZBIsFrozen(NSString *path);
NSString *ZBNormalizePath(NSString *_Nullable path);
/// 时间戳（yyyyMMdd-HHmmss），上游 ZBBackend.m 原样。
NSString *ZBTimestamp(void);

NS_ASSUME_NONNULL_END
