// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelBackend.h
//  LilaShift
//
//  Objective-C facade over the vendored kernel read/write backend
//  (see Vendor/VENDORED-MANIFEST.md) and its SpringBoard remote-call
//  session. Swift talks only to this header; the vendored C/ObjC
//  internals stay behind it.
//
//  The session is temporary by design: it lives in this process,
//  dies with it, and a device reboot invalidates everything it
//  changed. Nothing here persists kernel state to disk.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^KernelBackendLogBlock)(NSString *line);

/// Starts the one process-wide kernel session. A repeated call
/// succeeds when the existing session is ready. Cold starts can
/// take a while (the exact kernelcache may be downloaded and
/// cached first), so call this off the main thread.
FOUNDATION_EXPORT BOOL KernelBackendInitialize(
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Restores the kernel state the session owns and releases it.
/// Must run before the process exits; never close the session's
/// sockets any other way.
FOUNDATION_EXPORT void KernelBackendTeardown(void);

FOUNDATION_EXPORT BOOL KernelBackendIsReady(void);

/// True when the session can also drive the SpringBoard
/// remote-call session (verified socket carrier + layout).
FOUNDATION_EXPORT BOOL KernelBackendRemoteCallAvailable(void);

/// Cross-process getpid self-test against SpringBoard. Proves the
/// remote-call path end to end without changing anything.
FOUNDATION_EXPORT BOOL KernelBackendRemoteSelfTest(
    pid_t *remotePID, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// One wake-animation settings object whose fade duration was
/// changed, with the exact original bit pattern to restore.
@interface KernelBacklightChange : NSObject
@property (nonatomic) uint64_t settingsObject;
@property (nonatomic) uint64_t originalBits;
@end

/// Sets the backlight fade duration to zero on every distinct
/// wake-animation settings object in SpringBoard (all backlight
/// sources x wake/sleep combinations). On success, `changes`
/// receives one record per object actually written, carrying the
/// original value for an exact restore.
FOUNDATION_EXPORT BOOL KernelBackendApplyBacklightFadeOff(
    NSArray<KernelBacklightChange *> *_Nullable *_Nullable changes,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Writes the recorded originals back, newest first, verifying
/// each value after writing. A record that fails to verify is
/// reported through the error and left in the caller's journal.
FOUNDATION_EXPORT BOOL KernelBackendRestoreBacklightFade(
    NSArray<KernelBacklightChange *> *changes,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// One 64-bit slot in SpringBoard whose value the wake-animation
/// payload changed: the object holding the slot, the ivar's byte
/// offset inside that object, and the exact original bit pattern
/// to restore. Offsets are recorded per slot because the payload
/// writes slots on two different classes (the per-source settings
/// objects and their nested content settings objects).
@interface KernelWakeSlotChange : NSObject
@property (nonatomic) uint64_t targetObject;
@property (nonatomic) uint64_t ivarOffset;
@property (nonatomic) uint64_t originalBits;
@property (nonatomic) uint64_t appliedBits;
@end

/// Zeroes the wake animation on every distinct wake-animation
/// settings object: the outer speed multipliers go to 1000x and
/// the nested content settings' duration/delay go to zero with
/// its speed at 1000x, so a wake renders its final frame at once.
/// The backlight fade duration is NOT touched here; it belongs
/// to the backlight payload above, and the two payloads never
/// write the same slot. On success, `changes` receives one
/// record per slot actually written, each carrying the slot's
/// offset and original value for an exact restore.
FOUNDATION_EXPORT BOOL KernelBackendApplyWakeAnimationOff(
    NSArray<KernelWakeSlotChange *> *_Nullable *_Nullable changes,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Writes the recorded originals back, newest first, verifying
/// each value after writing. A record that fails to verify is
/// reported through the error and left in the caller's journal.
FOUNDATION_EXPORT BOOL KernelBackendRestoreWakeSlots(
    NSArray<KernelWakeSlotChange *> *changes,
    KernelBackendLogBlock _Nullable logger, NSError **error);

NS_ASSUME_NONNULL_END
