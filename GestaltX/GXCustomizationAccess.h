// SPDX-License-Identifier: GPL-3.0-only
// Container identity follows forcequitOS's fsgetpath research; PosterBoard
// targets follow Gester (MIT) and Erosion (GPL-3.0). See GXCustomizationAccess.m
// and Licenses/ThirdPartyNotices.txt for sources and complete licenses.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GXCustomizationAccess : NSObject
+ (nullable NSString *)containerForIdentifier:(NSString *)identifier NS_SWIFT_NAME(container(for:));
+ (int64_t)acquirePath:(NSString *)path;
/// Acquires a lease for `path`, runs `operation` while the lease is
/// held, then releases it. Returns NO without running `operation` when
/// no lease could be acquired. Callers that resolved a third-party
/// container through the lease + identity checks above must run their
/// file work through this entry: the path itself is never inside this
/// app's home or group containers, so access is proven by the lease,
/// not by the path's shape.
+ (BOOL)performWithLeaseForPath:(NSString *)path operation:(void (NS_NOESCAPE ^)(void))operation NS_SWIFT_NAME(withLease(for:_:));
+ (BOOL)openApplication:(NSString *)identifier;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)launchApplications;
+ (nullable NSString *)launchContainerForIdentifier:(NSString *)identifier NS_SWIFT_NAME(launchContainer(for:));
+ (nullable NSString *)applicationContainerForIdentifier:(NSString *)identifier hint:(nullable NSString *)hint NS_SWIFT_NAME(applicationContainer(for:hint:));
+ (NSDictionary<NSString *,NSString *> *)applicationGroupContainersForIdentifier:(NSString *)identifier NS_SWIFT_NAME(applicationGroupContainers(for:));
/// Names of the entries inside the shared AppGroup parent
/// directory, enumerated while holding a lease for it; nil when
/// no lease could be acquired. The parent directory belongs to no
/// app, so a plain listing is denied on device and a lexical
/// path check could never authorize it (P1-5).
+ (nullable NSArray<NSString *> *)sharedAppGroupEntryNames NS_SWIFT_NAME(sharedAppGroupEntryNames());
+ (NSDictionary<NSString *, id> *)launchApplicationInventory:(BOOL)discover;
+ (NSDictionary<NSString *, id> *)verifyLaunchApplication:(NSDictionary<NSString *, id> *)metadata;
@end
NS_ASSUME_NONNULL_END
