// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelPrimitives.h
//  LilaShift
//
//  The kernel channel's facade primitives: the four general
//  remote-call capabilities every future kernel payload is built
//  from — object messages, main-thread dispatch, symbol-resolved
//  function calls, and method-implementation replacement — plus
//  the block memory read/write they stand on.
//
//  These are LilaShift's own facade code, written against the
//  vendored remote-call API. The capability *shape* follows the
//  remote-ObjC surface the audit of the Cyanide tree documented
//  (AGPL-3.0 facts only; no code is taken from that tree — see
//  THIRD_PARTY_NOTICES.md).
//
//  Contract shared by every primitive:
//   - The session must be ready AND the live proof must have
//     passed in this session. Not ready →
//     KernelPrimitiveErrorNotReady; ready but unproven →
//     KernelPrimitiveErrorUnproven. "Unproven" means
//     *undetermined*, not failed: no primitive acts on offsets
//     the live proof has not validated, and none reports a fake
//     success.
//   - A remote-side failure is KernelPrimitiveErrorRemote with
//     the underlying error's wording preserved in the message.
//   - Anything a primitive changes carries its own rollback:
//     implementation replacements return a change record whose
//     restore function writes the original back and verifies it.
//

#import <Foundation/Foundation.h>

#import "KernelBackend.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KernelPrimitiveError) {
    /// The live proof has not passed in this session: the
    /// capability is undetermined, not unavailable.
    KernelPrimitiveErrorUnproven = 200,
    /// The kernel session itself is not running.
    KernelPrimitiveErrorNotReady = 201,
    /// The caller passed an argument the primitive cannot honour.
    KernelPrimitiveErrorBadArgument = 202,
    /// The remote side failed or did not provide what was asked.
    KernelPrimitiveErrorRemote = 203,
    /// A write did not verify when read back.
    KernelPrimitiveErrorVerify = 204,
};

/// One message argument. The remote-call transport is
/// register-width integers; the kind records the caller's intent
/// (a double travels as its bit pattern, an object as its
/// address) so recipes read truthfully at the call site.
@interface KernelPrimitiveArgument : NSObject
@property (nonatomic, readonly) uint64_t bits;
+ (instancetype)integer:(uint64_t)value;
+ (instancetype)object:(uint64_t)address;
+ (instancetype)doubleValue:(double)value;
@end

/// Sends one message to a remote object (or class) with up to
/// six register-width arguments and returns the raw result bits.
/// The selector must exist on the receiver; a missing selector
/// is a remote failure, not a silent no-op.
FOUNDATION_EXPORT BOOL KernelPrimitiveSendMessage(
    uint64_t receiver, NSString *selector,
    NSArray<KernelPrimitiveArgument *> *arguments,
    uint64_t *result, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// Runs a one-object-argument selector on the target's main
/// thread via performSelectorOnMainThread:withObject:waitUntilDone:.
/// With `wait` set, success means the selector ran to completion
/// on the main thread (the dispatch API returns no result value,
/// so none is reported). Without `wait`, success means only that
/// the call was dispatched; the caller must not treat the
/// selector's effect as confirmed.
FOUNDATION_EXPORT BOOL KernelPrimitiveDispatchToMainThread(
    uint64_t receiver, NSString *selector, uint64_t objectArgument,
    BOOL wait, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// Resolves a C symbol in the target process with dlsym
/// (RTLD_DEFAULT) and returns its address. Zero is a remote
/// failure: the symbol does not resolve in the target.
FOUNDATION_EXPORT BOOL KernelPrimitiveResolveSymbol(
    NSString *symbolName, uint64_t *address,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Calls a C function in the target process, resolved by symbol
/// name, with up to six register-width arguments.
FOUNDATION_EXPORT BOOL KernelPrimitiveCallFunction(
    NSString *symbolName,
    NSArray<KernelPrimitiveArgument *> *arguments,
    uint64_t *result, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// Creates a remote NSString and returns its address.
FOUNDATION_EXPORT BOOL KernelPrimitiveCreateString(
    NSString *string, uint64_t *object,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Creates a remote NSNumber from a 64-bit integer.
FOUNDATION_EXPORT BOOL KernelPrimitiveCreateIntegerNumber(
    int64_t value, uint64_t *object,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Creates a remote NSArray by adding the given remote objects
/// one at a time to a mutable array (the transport has no
/// variadic form, so arrayWithObjects: is not used).
FOUNDATION_EXPORT BOOL KernelPrimitiveCreateArray(
    NSArray<NSNumber *> *remoteObjects, uint64_t *object,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// One recorded implementation replacement: everything needed
/// to put the original implementation back.
@interface KernelIMPChange : NSObject
@property (nonatomic, copy) NSString *className;
@property (nonatomic, copy) NSString *selectorName;
@property (nonatomic) BOOL classMethod;
@property (nonatomic) uint64_t originalIMP;
@property (nonatomic) uint64_t appliedIMP;
@end

/// Reads the current implementation (IMP) of a method.
FOUNDATION_EXPORT BOOL KernelPrimitiveMethodImplementation(
    NSString *className, NSString *selectorName, BOOL classMethod,
    uint64_t *implementation, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// Replaces a method's implementation and returns the change
/// record. The replacement is verified by reading the IMP back.
FOUNDATION_EXPORT BOOL KernelPrimitiveReplaceImplementation(
    NSString *className, NSString *selectorName, BOOL classMethod,
    uint64_t replacementIMP,
    KernelIMPChange *_Nullable *_Nullable change,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Replaces a method's implementation with the implementation of
/// -[NSObject isProxy] — the canonical "always returns NO (false)"
/// body — and returns the change record. This is the
/// force-returns-false shape interface recipes build on.
FOUNDATION_EXPORT BOOL KernelPrimitiveForceReturnsFalse(
    NSString *className, NSString *selectorName, BOOL classMethod,
    KernelIMPChange *_Nullable *_Nullable change,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Writes a change record's original implementation back and
/// verifies it. The rollback path for both replacement calls.
FOUNDATION_EXPORT BOOL KernelPrimitiveRestoreImplementation(
    KernelIMPChange *change, KernelBackendLogBlock _Nullable logger,
    NSError **error);

/// Reads up to 4096 bytes from the target process, eight bytes at
/// a time through the remote OSAtomicAdd64 read. `address` must
/// be 8-byte aligned; this is a slow diagnostic path, not a bulk
/// transfer channel.
FOUNDATION_EXPORT BOOL KernelPrimitiveReadMemory(
    uint64_t address, NSUInteger length, NSData *_Nullable *_Nullable data,
    KernelBackendLogBlock _Nullable logger, NSError **error);

/// Writes data into the target process eight bytes at a time
/// through the remote OSAtomicAdd64 delta write, verifying every
/// word after writing. `address` must be 8-byte aligned and the
/// length a multiple of eight. Callers that need the original
/// bytes back read them first with KernelPrimitiveReadMemory —
/// that read is the rollback record.
FOUNDATION_EXPORT BOOL KernelPrimitiveWriteMemory(
    uint64_t address, NSData *data,
    KernelBackendLogBlock _Nullable logger, NSError **error);

NS_ASSUME_NONNULL_END
