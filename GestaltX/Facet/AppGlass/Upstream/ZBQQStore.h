// SPDX-License-Identifier: GPL-3.0-or-later
//
//  ZBQQStore.h
//  LilaShift port (2026-12-26) of the QQ liquid-glass store
//  interface from GlassForSlabs v2.2 (VincentGan260, GPL-3.0),
//  Sources/ObjC/ZBStores.h — interface unchanged from upstream;
//  see the port note in ZBQQStore.m.
//

#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"

NS_ASSUME_NONNULL_BEGIN

@interface ZBQQStore : NSObject
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

NS_ASSUME_NONNULL_END
