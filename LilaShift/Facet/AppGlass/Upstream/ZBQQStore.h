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
/// Pure per-key MMKV target for a setEnabled: pass. Enabling
/// always targets the single byte 1. Disabling targets the
/// byte recorded in the account's OriginalSettings when the
/// key existed before our first write (presentFlag/valueKey),
/// and nil — the key must not exist — when it did not, or
/// when there is no record at all. Never an unconditional 0:
/// that left a residue entry on accounts that never had the
/// key and switched off keys the server-side gray rollout
/// had already turned on.
+ (nullable NSData *)qqTargetValueForEnabled:(BOOL)enabled
                                    original:(nullable NSDictionary *)original
                                 presentFlag:(NSString *)presentFlag
                                    valueKey:(NSString *)valueKey;
+ (ZBResult *)inspectWithLog:(NSMutableString *)log;
+ (ZBResult *)setEnabled:(BOOL)enabled log:(NSMutableString *)log;
+ (ZBResult *)restoreLog:(NSMutableString *)log;
@end

NS_ASSUME_NONNULL_END
