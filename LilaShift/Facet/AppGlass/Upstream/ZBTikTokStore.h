// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ZBTikTokStore.h
//  LilaShift port (2026-12-26) of the TikTok/Aweme liquid-glass store
//  interface from GlassForSlabs v2.2 (VincentGan260, GPL-3.0),
//  Sources/ObjC/ZBStores.h — the interface below is upstream's,
//  retargeted at Douyin (com.ss.iphone.ugc.Aweme); see the port note
//  in ZBTikTokStore.m. The store implementation originates from
//  GlassAssistant 2.0.0 / 2.1.0 (ssdsl0126, GPL-3.0-or-later, based
//  on WCDuoGlass).
//

#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"

NS_ASSUME_NONNULL_BEGIN

@interface ZBTikTokStore : NSObject
/// 只读检查抖音启动快照、Libra groupData 与辅助缓存状态（不写目标文件）。
/// groupData 的空占位/整行缺失、settings 与 ab_chunk 的缺失都按存在性
/// 单列报告（info 的 groupRowState 等字段），不算检查失败。
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
/// 同步启用/关闭：同一个 SQLite 事务内按存在性同步 persistDataKey
/// （必写）、groupData、settings 与 chunk/元数据（缺失的落点跳过）。
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
/// 按首次基线恢复两个玻璃开关；没有新基线时回退清理旧版遗留备份。
+ (ZBResult *)restoreLog:(NSMutableString *)log;
/// 同一写路的其它 Aweme 存储栈目标（TikTok 独立条目，
/// com.zhiliaoapp.musically）：只换目标 bundle、备份命名空间与
/// 文案应用名，落点与事务语义与抖音入口完全一致。
+ (ZBResult *)inspectForBundle:(NSString *)bundle backupName:(NSString *)backup
                   displayName:(NSString *)name log:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled forBundle:(NSString *)bundle backupName:(NSString *)backup
             displayName:(NSString *)name log:(NSMutableString *)log;
+ (ZBResult *)restoreForBundle:(NSString *)bundle backupName:(NSString *)backup
                   displayName:(NSString *)name log:(NSMutableString *)log;
@end

NS_ASSUME_NONNULL_END
