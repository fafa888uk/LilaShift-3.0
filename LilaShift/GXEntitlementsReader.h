// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// Runtime entitlement reading adapted from LCSign's LCEntitlementsReader
// (https://sign.lc; no public license stated for LCSign, none asserted here).
// Reimplemented for GestaltX; no LCSign code is bundled.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GXEntitlementsReader : NSObject
/// YES when the current process is hosted inside LiveContainer / LiveProcess.
/// (GestaltX 1.2.4: GXMGTokenAccess's protected-group checks read these.)
+ (BOOL)isRunningInLiveContainer;
/// LiveContainer's active App Group identifier, or nil outside LiveContainer.
+ (nullable NSString *)liveContainerActiveAppGroup;
/// LiveContainer's active App Group container path, or nil outside LiveContainer.
+ (nullable NSString *)liveContainerAppGroupPath;
/// All accessible signed groups, so the app can find files sent by its extension.
+ (NSArray<NSString *> *)usableAppGroups;
/// App Groups reported by iOS for this process. No embedded-signature fallback.
+ (nullable NSArray<NSString *> *)effectiveAppGroups;
/// Every App Group in the signature, in signature order, whether or
/// not its container resolves. The lease path uses the first entry as
/// its fallback candidate when no signed group resolves a container.
+ (NSArray<NSString *> *)signedAppGroups;
/// The usable-candidate ordering rule, pure over its inputs so
/// it is testable without a signed device binary: the bundle's
/// own group and the Aurora group first when signed (the
/// existing own-group preference), then every remaining signed
/// `group.` group in signature order (P2-1 — the signature's own
/// order is preserved; the rest are no longer re-sorted
/// alphabetically).
+ (NSArray<NSString *> *)usableCandidateGroupsForSignedGroups:(NSArray<NSString *> *)signedGroups
                                                  bundleGroup:(NSString *)bundleGroup
    NS_SWIFT_NAME(usableCandidates(signed:bundleGroup:));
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
/// Effective (kernel-granted) value of one entitlement for this
/// process via SecTaskCopyValueForEntitlement, or nil when the
/// entitlement is absent or the lookup is unavailable. Callers
/// that must distinguish "absent" from "lookup failed" combine
/// this with the embedded-signature parser above.
+ (nullable id)effectiveEntitlementValueForKey:(NSString *)key;
/// Runs `block` inside @try/@catch and returns the NSException it
/// raised, or nil. HealthKit raises ObjC exceptions (not Swift
/// errors) when the signing certificate lacks the HealthKit
/// entitlement; Swift do/catch cannot intercept those, so every
/// HealthKit entry point goes through here and surfaces the
/// exception as page text instead of crashing.
+ (nullable NSException *)catchException:(void (^)(void))block
    NS_SWIFT_NAME(catchException(_:));
@end
NS_ASSUME_NONNULL_END
