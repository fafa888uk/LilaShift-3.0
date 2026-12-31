//
//  ZBJDStore.h
//  LilaShift 移植（2026-12-26，清单条目 13）：源为 blzs Glass
//  Assistant 的 JDGlassStore（源头 GlassForSlabs ZBJDStore，
//  GPL-3.0-or-later）；三落点键名/路径/写路与上游一致，容器
//  定位与授权改走紫序的 ZBGlassCompat 适配层。
//  本文件按 GPL-3.0-or-later 发布。
//
#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"
NS_ASSUME_NONNULL_BEGIN
NSDictionary *ZBJDDiscover(void);
NSDictionary *ZBJDInspect(NSString *container);
NSDictionary *ZBJDSetEnabled(NSString *container, BOOL enabled);
NSDictionary *ZBJDRestoreOriginal(NSString *container);
NSString *ZBJDBackupRoot(void);
NS_ASSUME_NONNULL_END
