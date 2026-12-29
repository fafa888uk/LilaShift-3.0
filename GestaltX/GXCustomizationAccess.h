// SPDX-License-Identifier: GPL-3.0-only
// Container identity follows forcequitOS's fsgetpath research; PosterBoard
// targets follow Gester (MIT) and Erosion (GPL-3.0). See GXCustomizationAccess.m
// and Licenses/ThirdPartyNotices.txt for sources and complete licenses.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GXCustomizationAccess : NSObject
+ (nullable NSString *)containerForIdentifier:(NSString *)identifier NS_SWIFT_NAME(container(for:));
/// Generic data-container resolution for any launch identifier
/// (GestaltX 1.2.4, restored in 60000009 D-10).
+ (nullable NSString *)resolveDataContainerForIdentifier:(NSString *)identifier NS_SWIFT_NAME(resolveDataContainer(for:));
+ (int64_t)acquirePath:(NSString *)path;
/// Access-route selection (GestaltX 1.2.4, restored in 60000009 D-01/D-10).
+ (NSInteger)selectedAccessRoute;
+ (void)setSelectedAccessRoute:(NSInteger)route;
+ (NSString *)accessRouteNameForValue:(NSInteger)route;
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
/// Entry infos for one directory, enumerated while holding a
/// lease for `path` (P1-6): each entry is a dictionary with
/// `name` (NSString), `isDirectory` (NSNumber BOOL), `size`
/// (NSNumber, the file's own size; 0 for directories) and
/// `modificationDate` (NSDate or NSNull). Nil when no lease
/// could be acquired or the directory could not be listed while
/// leased. The listing happens entirely inside the lease: only
/// the resulting values cross back to the caller, never a path
/// to be operated on after the lease is released.
+ (nullable NSArray<NSDictionary<NSString *, id> *> *)leasedEntryInfosAtPath:(NSString *)path NS_SWIFT_NAME(leasedEntryInfos(atPath:));
/// Recursive size measurement of one directory while holding a
/// lease for it (P1-6): total bytes and count of regular files
/// (symlinks never followed, hidden files skipped), stopping at
/// `maximumFiles` and reporting `truncated`. Returns a
/// dictionary with `byteCount`, `fileCount` and `truncated`
/// NSNumbers, or nil when no lease could be acquired or the
/// path is not a readable directory while leased.
+ (nullable NSDictionary<NSString *, NSNumber *> *)leasedDirectoryMeasurementAtPath:(NSString *)path maximumFiles:(NSInteger)maximumFiles NS_SWIFT_NAME(leasedDirectoryMeasurement(atPath:maximumFiles:));
+ (NSDictionary<NSString *, id> *)launchApplicationInventory:(BOOL)discover;
+ (NSDictionary<NSString *, id> *)verifyLaunchApplication:(NSDictionary<NSString *, id> *)metadata;
/// Fallback container enumeration ("pathleak" mechanism, GPL-3.0,
/// forcequit / Regitela by ichitaso): brute-force inode scan via
/// fsgetpath returning the DIRECT child paths of `parent` on the
/// same filesystem. Used when the LaunchServices graph cannot
/// name a container parent's children. The scan is bounded by a
/// baseline inode taken from a probe file in the temporary
/// directory (same volume) and by a 45-second deadline; an empty
/// array means "nothing found / scan unavailable", never a
/// fabricated result.
+ (NSArray<NSString *> *)pathleakChildPathsOfParent:(NSString *)parent NS_SWIFT_NAME(pathleakChildPaths(ofParent:));
@end
NS_ASSUME_NONNULL_END
