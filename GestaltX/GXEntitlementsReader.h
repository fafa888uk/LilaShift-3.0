// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// Runtime entitlement reading adapted from LCSign's LCEntitlementsReader
// (https://sign.lc; no public license stated for LCSign, none asserted here).
// Reimplemented for GestaltX; no LCSign code is bundled.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GXEntitlementsReader : NSObject
/// Resolves a usable container from this process's actual signed App Groups.
+ (nullable NSString *)usableAppGroup;
/// All accessible signed groups, so the app can find files sent by its extension.
+ (NSArray<NSString *> *)usableAppGroups;
/// App Groups reported by iOS for this process. No embedded-signature fallback.
+ (nullable NSArray<NSString *> *)effectiveAppGroups;
/// Every App Group in the signature, in signature order, whether or
/// not its container resolves. The lease path uses the first entry as
/// its fallback candidate when no signed group resolves a container.
+ (NSArray<NSString *> *)signedAppGroups;
/// The candidate rule for a device-access lease, pure over its
/// inputs so it is testable without a signed device binary: the
/// usable groups when any signed group resolves a container,
/// otherwise the first signed group (Erosion's fallback — container
/// resolution failing is not proof the lease itself would be
/// denied), otherwise empty.
+ (NSArray<NSString *> *)leaseCandidatesForUsableGroups:(NSArray<NSString *> *)usableGroups
                                           signedGroups:(NSArray<NSString *> *)signedGroups
    NS_SWIFT_NAME(leaseCandidates(usable:signed:));
/// The lease candidates for this process's signature, from the one
/// rule above. Both lease acquisitions — `GXCustomizationAccess
/// acquirePath:` and the Swift Tier C MobileGestalt acquisition —
/// take their candidates from here, so the fallback cannot exist
/// on one path and not the other (P1-2).
+ (NSArray<NSString *> *)leaseCandidateGroups;
/// Bounded Mach-O/XML-signature parser, also usable with fixture data.
+ (nullable NSDictionary *)entitlementsInMachOData:(NSData *)data;
@end
NS_ASSUME_NONNULL_END
