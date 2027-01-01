#import "krw_util.h"

#import <string.h>
#import <sys/sysctl.h>

BOOL KRWIsCanonicalKernelAddress(uint64_t address) {
    // Kernel logical tags occupy bits 59:56. Normalize only those four bits
    // for validation. The carrier still receives the original tagged address.
    uint64_t normalized = address | 0x0f00000000000000ULL;
    return (normalized & 0xffff800000000000ULL) ==
        0xffff800000000000ULL;
}

BOOL KRWTargetHasHardwareMTE(void) {
    static int mte = -1;
    if (mte < 0) {
        int value = 0;
        size_t size = sizeof(value);
        if (sysctlbyname("hw.optional.arm.FEAT_MTE", &value, &size,
                         NULL, 0) == 0 && value) {
            mte = 1;
        } else {
            value = 0;
            size = sizeof(value);
            if (sysctlbyname("hw.optional.arm.FEAT_MTE2", &value, &size,
                             NULL, 0) == 0 && value) {
                mte = 1;
            } else {
                mte = 0;
            }
        }
    }
    return mte == 1;
}

uint64_t KRWAddressForKernelAccessWithMTE(uint64_t address, BOOL hasMTE) {
    const uint64_t tagMask = 0x0f00000000000000ULL;
    const uint64_t canonical = address | tagMask;
    // Classic 39-bit kernels store sign-extension ones in bits 59:56; only
    // 42-bit kernel pointers carry a kalloc/MTE tag in that nibble.
    if ((canonical >> 40) != 0xfffffeULL) return canonical;
    if (hasMTE) return address;
    // On non-MTE parts the tag nibble is a software allocator tag that the
    // kernel's direct memory paths / access_ok() reject; strip it.
    return canonical;
}

uint64_t KRWAddressForKernelAccess(uint64_t address) {
    return KRWAddressForKernelAccessWithMTE(
        address, KRWTargetHasHardwareMTE());
}

NSString *KRWHex64(uint64_t value) {
    return [NSString stringWithFormat:@"0x%016llx", value];
}

uint32_t KRWRead32(NSData *data, NSUInteger offset) {
    if (offset > data.length || sizeof(uint32_t) > data.length - offset) {
        return 0;
    }
    uint32_t value = 0;
    memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    return value;
}

uint64_t KRWRead64(NSData *data, NSUInteger offset) {
    if (offset > data.length || sizeof(uint64_t) > data.length - offset) {
        return 0;
    }
    uint64_t value = 0;
    memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    return value;
}

BOOL KRWWrite32(NSMutableData *data, NSUInteger offset, uint32_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}

BOOL KRWWrite64(NSMutableData *data, NSUInteger offset, uint64_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}
