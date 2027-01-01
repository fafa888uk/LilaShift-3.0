// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelBackend.m
//  LilaShift
//
//  Facade over the vendored kernel backend and its remote-call
//  session, plus the milestone-1 payload (backlight fade off).
//
//  The remote-call helper shapes (class lookup with a remote
//  NSClassFromString fallback, integer-only message sends, and
//  reading/writing a remote double slot through OSAtomicAdd64)
//  follow the Facet remote-call actions (GPL-3.0, see
//  Vendor/VENDORED-MANIFEST.md). The backlight payload follows
//  the wake-animation settings recipe — controller, per-source
//  settings objects, `_backlightFadeDuration` ivar — first
//  published by the Cyanide home ports (AGPL-3.0, credited in
//  THIRD_PARTY_NOTICES.md); the code here is written against the
//  vendored remote-call API, not copied from either tree.
//

#import "KernelBackend.h"

#import "krw.h"
#import "Vendor/RemoteCall/demo_target.h"
#import "Vendor/RemoteCall/remotecall/duo_milestone.h"

#import <libkern/OSAtomic.h>
#import <string.h>

static NSError *KBError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"LilaShift.KernelChannel" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// MARK: - Live proof state

static BOOL gKBLiveProofPassed = NO;
static NSString *gKBLiveProofFailureReason = nil;
static NSString *gKBLiveProofSummary = nil;

static void KBRecordLiveProofOutcome(BOOL passed, NSString *reason,
                                     NSString *summary) {
    gKBLiveProofPassed = passed;
    gKBLiveProofFailureReason = [reason copy];
    gKBLiveProofSummary = [summary copy];
}

static NSString *KBBuildLiveProofSummary(void) {
    const RCDemoLayout *layout = RCDemoCurrentLayout();
    if (!layout) return nil;
    return [NSString stringWithFormat:
        @"target=%@ va=%u self_proc=0x%llx self_task=0x%llx "
         "kstackptr=0x%x slide=0x%x tro=0x%x",
        layout->target == RCDemoTargetDuo ? @"duo" : @"other",
        layout->kernel_va_bits,
        (unsigned long long)layout->self_proc,
        (unsigned long long)layout->self_task,
        layout->thread_machine_kstackptr,
        layout->task_shared_region_slide,
        layout->thread_t_tro];
}

BOOL KernelBackendRunLiveProof(KernelBackendLogBlock logger,
                               NSError **error) {
    if (!krw_is_ready()) {
        if (error) *error = KBError(2, @"kernel session is not ready");
        return NO;
    }
    NSString *reason = nil;
    BOOL passed = RCDemoResolveTarget(&reason);
    if (passed) {
        NSString *summary = KBBuildLiveProofSummary();
        KBRecordLiveProofOutcome(YES, nil, summary);
        if (logger) {
            logger([NSString stringWithFormat:
                @"live proof passed (%@)",
                summary ?: @"layout resolved"]);
        }
        return YES;
    }
    NSString *detail = reason.length
        ? reason : @"live layout proof failed";
    KBRecordLiveProofOutcome(NO, detail, nil);
    if (logger) logger([NSString stringWithFormat:
        @"live proof failed: %@", detail]);
    if (error) *error = KBError(3, detail);
    return NO;
}

BOOL KernelBackendLiveProofPassed(void) {
    return gKBLiveProofPassed;
}

NSString *KernelBackendLiveProofFailureReason(void) {
    return gKBLiveProofFailureReason;
}

NSString *KernelBackendLiveProofSummary(void) {
    return gKBLiveProofSummary;
}

BOOL KernelBackendInitialize(KernelBackendLogBlock logger, NSError **error) {
    int status = krw_init(logger);
    if (status != KRWStatusOK) {
        if (error) {
            NSString *detail = krw_last_error();
            *error = KBError(status, detail.length
                ? detail : @"Kernel session setup failed");
        }
        return NO;
    }
    // The raw kernel session is up. Run the live proof before
    // anything may use the remote-call surface: until the resolver
    // has proven the layout against the live kernel, the surface
    // and the facade primitives report "undetermined" instead of
    // acting on unproven offsets. A failed proof does not fail
    // the session itself — the raw session stays usable and the
    // proof can be re-run — but nothing downstream may treat the
    // layout as proven.
    if (!gKBLiveProofPassed) {
        (void)KernelBackendRunLiveProof(logger, NULL);
    }
    return YES;
}

void KernelBackendTeardown(void) {
    KBRecordLiveProofOutcome(NO, nil, nil);
    if (krw_is_ready()) (void)krw_deinit();
}

BOOL KernelBackendIsReady(void) {
    return krw_is_ready();
}

BOOL KernelBackendRemoteCallAvailable(void) {
    return krw_is_ready() && gKBLiveProofPassed &&
        krw_duo_remotecall_milestone_is_supported();
}

BOOL KernelBackendRemoteSelfTest(pid_t *remotePID,
                                 KernelBackendLogBlock logger,
                                 NSError **error) {
    if (!remotePID) {
        if (error) *error = KBError(1, @"missing PID output");
        return NO;
    }
    return krw_duo_getpid(remotePID, logger, error);
}

// MARK: - Remote helpers (valid only inside a perform-operation block)

static BOOL KBMsg(RCDuoRemoteContext *remote, uint64_t receiver,
                  const char *selector, uint64_t a1, uint64_t a2,
                  uint64_t a3, uint64_t a4, uint64_t *result,
                  NSError **error) {
    uint64_t args[4] = {a1, a2, a3, a4};
    return RCDuoRemoteSendMessage(remote, receiver, selector, args, 4,
                                  result, error);
}

static BOOL KBCall(RCDuoRemoteContext *remote, const char *symbol,
                   const uint64_t *args, NSUInteger count,
                   uint64_t *result, NSError **error) {
    return RCDuoRemoteCallFunction(remote, symbol, args, count, result,
                                   error);
}

static uint64_t KBClass(RCDuoRemoteContext *remote, const char *name) {
    uint64_t cls = RCDuoRemoteLookupClass(remote, name);
    if (cls) return cls;
    uint64_t str = RCDuoRemoteCreateString(remote, name, NULL);
    if (!str) return 0;
    (void)RCDuoRemoteCallFunction(remote, "NSClassFromString", &str, 1,
                                  &cls, NULL);
    return cls;
}

static BOOL KBRequire(uint64_t value, const char *what, NSError **error) {
    if (value) return YES;
    if (error) *error = KBError(100, [NSString stringWithFormat:
        @"SpringBoard did not provide %s", what]);
    return NO;
}

// Reads one 64-bit slot in the remote process. OSAtomicAdd64 runs
// in the remote process, returns the new value, so adding zero
// reads bit-for-bit.
static BOOL KBRemoteRead64(RCDuoRemoteContext *remote, uint64_t address,
                           uint64_t *bits, NSError **error) {
    uint64_t args[2] = {0, address};
    return KBCall(remote, "OSAtomicAdd64", args, 2, bits, error);
}

// Writes one 64-bit slot by adding the signed delta, then verifies
// by reading the slot back.
static BOOL KBRemoteWrite64(RCDuoRemoteContext *remote, uint64_t address,
                            uint64_t bits, NSError **error) {
    uint64_t old = 0;
    if (!KBRemoteRead64(remote, address, &old, error)) return NO;
    uint64_t args[2] = {(uint64_t)(int64_t)((int64_t)bits - (int64_t)old),
                        address};
    uint64_t written = 0;
    if (!KBCall(remote, "OSAtomicAdd64", args, 2, &written, error))
        return NO;
    if (written != bits) {
        if (error) *error = KBError(101,
            @"SpringBoard value did not verify after writing");
        return NO;
    }
    return YES;
}

// Resolves the byte offset of the named ivar on the object's
// class, inside the remote process.
static BOOL KBIvarOffset(RCDuoRemoteContext *remote, uint64_t object,
                         const char *ivarName, uint64_t *offsetOut,
                         NSError **error) {
    uint64_t objectClass = 0;
    if (!KBCall(remote, "object_getClass", &object, 1, &objectClass,
                error) ||
        !KBRequire(objectClass, "the object's class", error))
        return NO;
    uint64_t nameObject = RCDuoRemoteCreateString(remote, ivarName,
                                                  error);
    if (!KBRequire(nameObject, "the ivar name", error)) return NO;
    uint64_t nameCString = 0;
    if (!KBMsg(remote, nameObject, "UTF8String", 0, 0, 0, 0, &nameCString,
               error) ||
        !KBRequire(nameCString, "the ivar name bytes", error))
        return NO;
    uint64_t ivarArgs[2] = {objectClass, nameCString};
    uint64_t ivar = 0;
    if (!KBCall(remote, "class_getInstanceVariable", ivarArgs, 2, &ivar,
                error) ||
        !KBRequire(ivar, "the named ivar", error))
        return NO;
    uint64_t offset = 0;
    if (!KBCall(remote, "ivar_getOffset", &ivar, 1, &offset, error) ||
        !KBRequire(offset, "the ivar offset", error))
        return NO;
    *offsetOut = offset;
    return YES;
}

// Resolves the byte offset of `_backlightFadeDuration` on the
// settings object's class, inside the remote process.
static BOOL KBBacklightIvarOffset(RCDuoRemoteContext *remote,
                                  uint64_t settings, uint64_t *offsetOut,
                                  NSError **error) {
    return KBIvarOffset(remote, settings, "_backlightFadeDuration",
                        offsetOut, error);
}

@implementation KernelBacklightChange
@end

BOOL KernelBackendApplyBacklightFadeOff(
    NSArray<KernelBacklightChange *> **changes,
    KernelBackendLogBlock logger, NSError **error) {
    __block NSMutableArray<KernelBacklightChange *> *applied =
        [NSMutableArray array];
    __block NSError *innerError = nil;
    BOOL ok = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **operationError) {
        uint64_t cls = KBClass(remote, "SBScreenWakeAnimationController");
        uint64_t controller = 0;
        if (!KBRequire(cls, "SBScreenWakeAnimationController",
                       operationError) ||
            !KBMsg(remote, cls, "sharedInstance", 0, 0, 0, 0, &controller,
                   operationError) ||
            !KBRequire(controller, "the wake animation controller",
                       operationError))
            return NO;
        if (!RCDuoRemoteLookupSelector(remote,
                "_animationSettingsForBacklightChangeSource:isWake:")) {
            if (operationError) *operationError = KBError(102,
                @"SpringBoard has no per-source wake animation settings");
            return NO;
        }
        uint64_t seen[16] = {0};
        NSUInteger seenCount = 0;
        uint64_t ivarOffset = 0;
        for (uint64_t source = 0; source <= 3; source++) {
            for (uint64_t wake = 0; wake <= 1; wake++) {
                uint64_t settings = 0;
                if (!KBMsg(remote, controller,
                           "_animationSettingsForBacklightChangeSource:isWake:",
                           source, wake, 0, 0, &settings, operationError))
                    return NO;
                if (!settings) continue;
                BOOL duplicate = NO;
                for (NSUInteger i = 0; i < seenCount; i++) {
                    if (seen[i] == settings) { duplicate = YES; break; }
                }
                if (duplicate) continue;
                if (seenCount < 16) seen[seenCount++] = settings;
                if (!ivarOffset &&
                    !KBBacklightIvarOffset(remote, settings, &ivarOffset,
                                            operationError))
                    return NO;
                uint64_t address = settings + ivarOffset;
                uint64_t original = 0;
                if (!KBRemoteRead64(remote, address, &original,
                                    operationError))
                    return NO;
                if (original == 0) continue;  // already off; nothing to restore
                if (!KBRemoteWrite64(remote, address, 0, operationError))
                    return NO;
                KernelBacklightChange *change = [KernelBacklightChange new];
                change.settingsObject = settings;
                change.originalBits = original;
                [applied addObject:change];
            }
        }
        return YES;
    }, logger, &innerError);
    if (!ok) {
        // Best-effort undo of anything written before the failure,
        // inside a fresh operation; the caller keeps no journal
        // entries for a failed apply.
        if (applied.count) {
            (void)KernelBackendRestoreBacklightFade(applied, logger, NULL);
        }
        if (error) *error = innerError ?: KBError(103,
            @"Backlight fade change failed");
        return NO;
    }
    if (changes) *changes = [applied copy];
    return YES;
}

BOOL KernelBackendRestoreBacklightFade(
    NSArray<KernelBacklightChange *> *changes,
    KernelBackendLogBlock logger, NSError **error) {
    if (!changes.count) return YES;
    __block NSError *innerError = nil;
    BOOL ok = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **operationError) {
        uint64_t cls = KBClass(remote, "SBScreenWakeAnimationController");
        uint64_t controller = 0;
        if (!KBRequire(cls, "SBScreenWakeAnimationController",
                       operationError) ||
            !KBMsg(remote, cls, "sharedInstance", 0, 0, 0, 0, &controller,
                   operationError) ||
            !KBRequire(controller, "the wake animation controller",
                       operationError))
            return NO;
        // The settings objects are the same SpringBoard-session
        // objects the apply step recorded; re-derive the ivar
        // offset from the first live one instead of trusting a
        // cached number.
        uint64_t ivarOffset = 0;
        for (KernelBacklightChange *change in changes) {
            if (KBBacklightIvarOffset(remote, change.settingsObject,
                                       &ivarOffset, operationError))
                break;
        }
        if (!ivarOffset) return NO;
        for (KernelBacklightChange *change in
             [changes reverseObjectEnumerator]) {
            uint64_t address = change.settingsObject + ivarOffset;
            if (!KBRemoteWrite64(remote, address, change.originalBits,
                                 operationError))
                return NO;
            uint64_t readback = 0;
            if (!KBRemoteRead64(remote, address, &readback,
                                operationError) ||
                readback != change.originalBits) {
                if (operationError) *operationError = KBError(104,
                    @"Restored backlight fade value did not verify");
                return NO;
            }
        }
        return YES;
    }, logger, &innerError);
    if (!ok && error) {
        *error = innerError ?: KBError(105, @"Backlight fade restore failed");
    }
    return ok;
}

// MARK: - Wake animation payload

// The wake-animation payload follows the same wake-animation
// settings recipe family as the backlight payload — the
// controller's per-source settings objects and the speed /
// duration slots on them and on their nested content settings —
// first published by the Cyanide home ports (AGPL-3.0, credited
// in THIRD_PARTY_NOTICES.md entry 19). The implementation is
// written against the vendored remote-call API, not copied.

@implementation KernelWakeSlotChange
@end

static uint64_t KBDoubleBits(double value) {
    uint64_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

// Reads the double slot named by `ivarName` on `object`, and when
// it does not already hold `target`, writes `target` and records
// the slot (object, offset, original bits) in `applied`. A slot
// whose ivar does not exist on this object's class is a hard
// failure: the settings classes are fixed system classes, and a
// missing slot means this build's layout is not the one the
// recipe was written against — fail closed instead of applying
// a partial recipe.
static BOOL KBPokeDoubleSlot(RCDuoRemoteContext *remote, uint64_t object,
                             const char *ivarName, double target,
                             NSMutableArray<KernelWakeSlotChange *> *applied,
                             NSError **error) {
    uint64_t offset = 0;
    if (!KBIvarOffset(remote, object, ivarName, &offset, error))
        return NO;
    uint64_t address = object + offset;
    uint64_t original = 0;
    if (!KBRemoteRead64(remote, address, &original, error)) return NO;
    uint64_t targetBits = KBDoubleBits(target);
    if (original == targetBits) return YES;  // already set; nothing to restore
    if (!KBRemoteWrite64(remote, address, targetBits, error)) return NO;
    KernelWakeSlotChange *change = [KernelWakeSlotChange new];
    change.targetObject = object;
    change.ivarOffset = offset;
    change.originalBits = original;
    change.appliedBits = targetBits;
    [applied addObject:change];
    return YES;
}

BOOL KernelBackendApplyWakeAnimationOff(
    NSArray<KernelWakeSlotChange *> **changes,
    KernelBackendLogBlock logger, NSError **error) {
    __block NSMutableArray<KernelWakeSlotChange *> *applied =
        [NSMutableArray array];
    __block NSError *innerError = nil;
    BOOL ok = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **operationError) {
        uint64_t cls = KBClass(remote, "SBScreenWakeAnimationController");
        uint64_t controller = 0;
        if (!KBRequire(cls, "SBScreenWakeAnimationController",
                       operationError) ||
            !KBMsg(remote, cls, "sharedInstance", 0, 0, 0, 0, &controller,
                   operationError) ||
            !KBRequire(controller, "the wake animation controller",
                       operationError))
            return NO;
        if (!RCDuoRemoteLookupSelector(remote,
                "_animationSettingsForBacklightChangeSource:isWake:")) {
            if (operationError) *operationError = KBError(102,
                @"SpringBoard has no per-source wake animation settings");
            return NO;
        }
        uint64_t seen[16] = {0};
        NSUInteger seenCount = 0;
        for (uint64_t source = 0; source <= 3; source++) {
            for (uint64_t wake = 0; wake <= 1; wake++) {
                uint64_t settings = 0;
                if (!KBMsg(remote, controller,
                           "_animationSettingsForBacklightChangeSource:isWake:",
                           source, wake, 0, 0, &settings, operationError))
                    return NO;
                if (!settings) continue;
                BOOL duplicate = NO;
                for (NSUInteger i = 0; i < seenCount; i++) {
                    if (seen[i] == settings) { duplicate = YES; break; }
                }
                if (duplicate) continue;
                if (seenCount < 16) seen[seenCount++] = settings;
                if (!KBPokeDoubleSlot(remote, settings,
                                      "_speedMultiplierForWake", 1000.0,
                                      applied, operationError) ||
                    !KBPokeDoubleSlot(remote, settings,
                                      "_speedMultiplierForLiftToWake",
                                      1000.0, applied, operationError))
                    return NO;
                // The nested content settings object carries the
                // animation's own duration/speed/delay. It is a
                // pointer slot: read it, and only when it points
                // at a live object are its slots poked.
                uint64_t contentOffset = 0;
                if (!KBIvarOffset(remote, settings,
                                  "_contentWakeSettings", &contentOffset,
                                  operationError))
                    return NO;
                uint64_t content = 0;
                if (!KBRemoteRead64(remote, settings + contentOffset,
                                    &content, operationError))
                    return NO;
                if (!content) continue;
                if (!KBPokeDoubleSlot(remote, content, "_duration", 0.0,
                                      applied, operationError) ||
                    !KBPokeDoubleSlot(remote, content, "_speed", 1000.0,
                                      applied, operationError) ||
                    !KBPokeDoubleSlot(remote, content, "_delay", 0.0,
                                      applied, operationError))
                    return NO;
            }
        }
        if (!applied.count) {
            if (operationError) *operationError = KBError(106,
                @"No wake animation slots were changed");
            return NO;
        }
        return YES;
    }, logger, &innerError);
    if (!ok) {
        // Best-effort undo of anything written before the failure,
        // inside a fresh operation; the caller keeps no journal
        // entries for a failed apply.
        if (applied.count) {
            (void)KernelBackendRestoreWakeSlots(applied, logger, NULL);
        }
        if (error) *error = innerError ?: KBError(107,
            @"Wake animation change failed");
        return NO;
    }
    if (changes) *changes = [applied copy];
    return YES;
}

BOOL KernelBackendRestoreWakeSlots(
    NSArray<KernelWakeSlotChange *> *changes,
    KernelBackendLogBlock logger, NSError **error) {
    if (!changes.count) return YES;
    __block NSError *innerError = nil;
    BOOL ok = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **operationError) {
        for (KernelWakeSlotChange *change in
             [changes reverseObjectEnumerator]) {
            uint64_t address = change.targetObject + change.ivarOffset;
            if (!KBRemoteWrite64(remote, address, change.originalBits,
                                 operationError))
                return NO;
            uint64_t readback = 0;
            if (!KBRemoteRead64(remote, address, &readback,
                                operationError) ||
                readback != change.originalBits) {
                if (operationError) *operationError = KBError(108,
                    @"Restored wake animation value did not verify");
                return NO;
            }
        }
        return YES;
    }, logger, &innerError);
    if (!ok && error) {
        *error = innerError ?: KBError(109, @"Wake animation restore failed");
    }
    return ok;
}
