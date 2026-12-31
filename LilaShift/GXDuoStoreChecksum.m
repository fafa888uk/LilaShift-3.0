// SPDX-License-Identifier: GPL-3.0-only
//
//  GXDuoStoreChecksum.m
//  See GXDuoStoreChecksum.h. Independently implemented; no
//  ForceDuoApp code is copied.
//
#import "GXDuoStoreChecksum.h"
#include <dlfcn.h>

BOOL GXDuoStoreOpens(NSString *path, NSNumber **checksumOut) {
    if (checksumOut) *checksumOut = nil;
    void *handle = dlopen("/System/Library/PrivateFrameworks/CoreServicesStore.framework/CoreServicesStore",
                          RTLD_LAZY | RTLD_LOCAL);
    if (!handle) return NO;
    id (*openStore)(NSURL *, NSError **) =
        (id (*)(NSURL *, NSError **))dlsym(handle, "_CSStoreCreateWithURL");
    if (!openStore) return NO;
    NSError *error = nil;
    id store = openStore([NSURL fileURLWithPath:path], &error);
    if (store) return YES;
    NSNumber *checksum = error.userInfo[@"CalculatedChecksum"];
    if (checksumOut && [checksum isKindOfClass:NSNumber.class] &&
        checksum.unsignedLongLongValue <= UINT16_MAX) {
        *checksumOut = checksum;
    }
    return NO;
}
