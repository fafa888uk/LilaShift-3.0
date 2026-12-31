// SPDX-License-Identifier: GPL-3.0-only
#import <Foundation/Foundation.h>

#import "krw.h"
#import "duo_worker_io.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT BOOL krw_duo_remotecall_milestone_is_supported(void);

// A failed worker request must not fall back to controller-local kernel I/O.
FOUNDATION_EXPORT BOOL krw_duo_attach_worker_io(
    RCDuoWorkerIO *io, NSError **error);
FOUNDATION_EXPORT void krw_duo_detach_worker_io(void);
FOUNDATION_EXPORT BOOL krw_duo_worker_io_quarantined(void);

FOUNDATION_EXPORT BOOL krw_duo_remote_call(
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

// Runs only the cross-process getpid call and restores the target. It does
// not create the visual overlay. `remotePID` receives SpringBoard's PID.
FOUNDATION_EXPORT BOOL krw_duo_getpid(
    pid_t *remotePID,
    krw_log_block_t _Nullable logger,
    NSError **error);

/// Runs one caller-supplied operation in the same verified SpringBoard
/// RemoteCall session after the getpid preflight. The context is only valid
/// for the duration of the block.
typedef struct RCDuoRemoteContext RCDuoRemoteContext;
typedef BOOL (^RCDuoOperationBlock)(RCDuoRemoteContext *remote,
                                    NSError **error);

FOUNDATION_EXPORT BOOL krw_duo_perform_operation(
    RCDuoOperationBlock operation,
    krw_log_block_t _Nullable logger,
    NSError **error);

FOUNDATION_EXPORT uint64_t RCDuoRemoteLookupClass(
    RCDuoRemoteContext *remote, const char *name);
FOUNDATION_EXPORT uint64_t RCDuoRemoteLookupSelector(
    RCDuoRemoteContext *remote, const char *name);
FOUNDATION_EXPORT uint64_t RCDuoRemoteCreateString(
    RCDuoRemoteContext *remote, const char *utf8, NSError **error);
FOUNDATION_EXPORT uint64_t RCDuoRemoteAllocBuffer(
    RCDuoRemoteContext *remote, size_t size, NSError **error);
FOUNDATION_EXPORT BOOL RCDuoRemoteSendMessage(
    RCDuoRemoteContext *remote, uint64_t receiver, const char *selector,
    const uint64_t * _Nullable args, NSUInteger count,
    uint64_t * _Nullable result, NSError **error);
FOUNDATION_EXPORT BOOL RCDuoRemoteCallFunction(
    RCDuoRemoteContext *remote, const char *symbolName,
    const uint64_t * _Nullable args, NSUInteger count,
    uint64_t * _Nullable result, NSError **error);

NS_ASSUME_NONNULL_END
