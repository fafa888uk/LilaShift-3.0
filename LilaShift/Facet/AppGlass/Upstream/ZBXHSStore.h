// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ZBXHSStore.h
//  LilaShift port (2026-12-26) of the Xiaohongshu liquid-glass
//  store interface from GlassForSlabs v2.2 (VincentGan260,
//  GPL-3.0), Sources/ObjC/ZBStores.h — interface unchanged from
//  upstream; see the port note in ZBXHSStore.m.
//

#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"

NS_ASSUME_NONNULL_BEGIN

@interface ZBXHSStore : NSObject
/// mode: 0 = 全局版（activation-profile），1 = 直板优化版（phone-profile）
+ (ZBResult *)applyMode:(NSInteger)mode log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
/// 无原始备份时的兜底关闭：写入关闭值并移除当前机型的折叠匹配项。
+ (ZBResult *)disableLog:(NSMutableString *)log;
/// 只读检查当前配置状态（不写文件）；info[@"enabled"] 表示实际是否已开启。
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
/// 解除旧版本遗留的配置锁定（只读权限/UF_IMMUTABLE），避免小红书无法加载 MMKV。
+ (void)unlockLegacyLocks;
@end

NS_ASSUME_NONNULL_END
