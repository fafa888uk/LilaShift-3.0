//
//  ZBDPStore.h
//  玻璃助手 —— 大众点评（com.dianping.dpscope）液态玻璃数据层
//
//  LilaShift 移植（2026-12-26，清单条目 12）：源为 blzs Glass
//  Assistant 的 DianpingGlassStore（其本身移植自 VincentGan260/
//  GlassForSlabs 的 ZBDPStore，GPL-3.0-or-later）；键名/路径/
//  写入方式与上游一致。容器定位与授权改走紫序的 ZBGlassCompat
//  适配层（ZBBackend + ZB* 文件工具）。blzs 版备份无容器身份
//  校验的缺口由 Swift 胶水补齐：容器一律先经 AppGlassStore
//  .containers() 的 MCMMetadataIdentifier 元数据核对才传入本层。
//  本文件按 GPL-3.0-or-later 发布。
//

#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"
NS_ASSUME_NONNULL_BEGIN
NSDictionary *ZBDPDiscover(void);
NSDictionary *ZBDPInspect(NSString *container);
NSDictionary *ZBDPSetEnabled(NSString *container, BOOL enabled);
NSDictionary *ZBDPRestoreOriginal(NSString *container);
NSString *ZBDPBackupRoot(void);
NS_ASSUME_NONNULL_END
