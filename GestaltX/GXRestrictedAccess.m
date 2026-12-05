// SPDX-License-Identifier: GPL-3.0-only
// Product adapters: no private application inventory and no access grants.
#import "GXCustomizationAccess.h"
#import "GXLaunchServicesDatabase.h"
#import "GXEntitlementsReader.h"

@implementation GXCustomizationAccess
+ (nullable NSString *)containerForIdentifier:(NSString *)identifier {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:identifier] ? NSHomeDirectory() : nil;
}
+ (int64_t)acquirePath:(NSString *)path { return -1; }
+ (BOOL)openApplication:(NSString *)identifier { return NO; }
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)launchApplications { return @[]; }
+ (nullable NSString *)launchContainerForIdentifier:(NSString *)identifier { return nil; }
+ (nullable NSString *)applicationContainerForIdentifier:(NSString *)identifier hint:(nullable NSString *)hint {
    return [self containerForIdentifier:identifier];
}
+ (NSDictionary<NSString *, NSString *> *)applicationGroupContainersForIdentifier:(NSString *)identifier {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:identifier]) { return @{}; }
    NSMutableDictionary<NSString *, NSString *> *containers = [NSMutableDictionary dictionary];
    for (NSString *group in [GXEntitlementsReader usableAppGroups]) {
        NSURL *url = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
        if (url.path != nil) { containers[group] = url.path; }
    }
    return [containers copy];
}
+ (NSDictionary<NSString *, id> *)launchApplicationInventory:(BOOL)discover { return @{}; }
+ (NSDictionary<NSString *, id> *)verifyLaunchApplication:(NSDictionary<NSString *, id> *)metadata { return @{}; }
@end

@implementation GXLaunchServicesDatabase
+ (NSDictionary<NSString *, NSDictionary *> *)applications:(BOOL)discover { return @{}; }
+ (NSDictionary<NSString *, NSNumber *> *)sizesCalibratedWith:(NSDictionary<NSString *, NSNumber *> *)known { return @{}; }
@end
