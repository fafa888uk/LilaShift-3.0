// SPDX-License-Identifier: GPL-3.0-only
//
//  GXDuoStoreChecksum.h
//  Validates a CoreServicesStore v2 file through the system's own
//  CoreServicesStore framework and, when the only problem is the
//  store checksum, reports the checksum the framework calculated.
//  Format facts (private framework entry point and the
//  CalculatedChecksum error key) were cross-checked against
//  ForceDuoApp by 34306 (GPL-3.0); see THIRD_PARTY_NOTICES.md.
//
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns YES when CoreServicesStore opens the file at `path`.
/// When it refuses solely over the checksum, returns NO and, if
/// `checksumOut` is non-NULL, stores the calculated uint16 checksum.
BOOL GXDuoStoreOpens(NSString *path, NSNumber * _Nullable * _Nullable checksumOut);

NS_ASSUME_NONNULL_END
