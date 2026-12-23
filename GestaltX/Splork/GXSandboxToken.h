// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Sentinel lease returned by GXCustomizationAccess when an imported sandbox
/// extension token already covers the requested path. worse_query_release
/// treats it as a no-op.
FOUNDATION_EXPORT const int64_t GXSandboxTokenLeaseHandle;

@interface GXSandboxToken : NSObject

@property (class, nonatomic, copy) NSString *lastHelperToken;
@property (class, nonatomic, readonly) BOOL isHelperActivatedThisSession;
@property (class, nonatomic, readonly) BOOL isUnsandboxed;

+ (NSArray<NSString *> *)activeTokenPaths;
+ (NSArray<NSString *> *)savedTokenStrings;
+ (NSArray<NSString *> *)helperRoots;
+ (BOOL)hasTokenCoverageForPath:(NSString *)path NS_SWIFT_NAME(hasTokenCoverage(for:));

/// Consume previously saved external tokens (called at launch).
+ (void)consumeSavedTokens;

/// Consume one or more newline-separated external sandbox tokens.
/// Returns @{ @"consumed": NSNumber, @"paths": NSArray<NSString *> }.
+ (NSDictionary<NSString *, id> *)importTokens:(NSString *)raw;
+ (void)clearImportedTokens;

/// Grant the helper roots through the current access route and issue
/// transferable read-write sandbox tokens for other Bundle IDs.
/// Returns @{ @"tokens": NSArray, @"paths": NSArray, @"errors": NSArray,
///            @"combined": NSString }.
+ (NSDictionary<NSString *, id> *)activateHelper;

@end

NS_ASSUME_NONNULL_END
