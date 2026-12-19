// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GXLaunchServicesDatabase : NSObject
+ (NSDictionary<NSString *, NSDictionary *> *)applications:(BOOL)discover;
+ (NSDictionary<NSString *, NSNumber *> *)sizesCalibratedWith:(NSDictionary<NSString *, NSNumber *> *)known;
/// Validated LaunchServices store path: the saved path when its
/// container shape still checks out, otherwise (when `discover`)
/// the fsgetpath inode scan other features already rely on.
/// Directory listing cannot find this file: the store lives in an
/// InternalDaemon UUID container no sandboxed listing can enter,
/// which is why guessing candidate directories never worked.
+ (nullable NSString *)storePathDiscoveringIfNeeded:(BOOL)discover;
/// InternalDaemon container owning a validated store path, for
/// acquiring the worse_query lease around reads and writes.
+ (nullable NSString *)storeContainerForPath:(NSString *)path;
@end
NS_ASSUME_NONNULL_END
