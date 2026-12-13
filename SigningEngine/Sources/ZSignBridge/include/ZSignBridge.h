// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSData * _Nullable LSVerifiedProfile(NSData *raw);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable LSCertificate(NSData *archive, NSString *password);
FOUNDATION_EXPORT BOOL LSSignBundle(NSString *directory, NSString *identity, NSString *password,
                                    NSArray<NSString *> *profiles, NSArray<NSString *> *entitlements);
NS_ASSUME_NONNULL_END
