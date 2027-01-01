// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelPrimitives.m
//  LilaShift
//
//  Implementation of the kernel channel's facade primitives.
//  Written against the vendored remote-call API
//  (Vendor/RemoteCall/remotecall/duo_milestone.h); the
//  remote-helper shapes mirror the ones the concrete payloads in
//  KernelBackend.m already use (class lookup with a remote
//  NSClassFromString fallback, register-width message sends,
//  OSAtomicAdd64 slot reads/writes).
//
//  Main-thread dispatch note: the shape follows the documented
//  behaviour of performSelectorOnMainThread:withObject:
//  waitUntilDone: — with wait set, the calling thread blocks
//  until the selector has run on the main thread. The API
//  returns no value, so the primitive reports completion only,
//  never an invented result. The asynchronous form reports the
//  dispatch itself, explicitly not the effect.
//

#import "KernelPrimitives.h"

#import "Vendor/RemoteCall/remotecall/duo_milestone.h"

#import <string.h>

static NSError *KPError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"LilaShift.KernelChannel" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// The gate every primitive passes through before it may touch
/// the remote process. Undetermined is its own answer: a session
/// whose live proof has not passed gets
/// KernelPrimitiveErrorUnproven, never a best-effort attempt on
/// unproven offsets.
static BOOL KPRequireProven(NSError **error) {
    if (!KernelBackendIsReady()) {
        if (error) *error = KPError(KernelPrimitiveErrorNotReady,
            @"kernel session is not ready");
        return NO;
    }
    if (!KernelBackendLiveProofPassed()) {
        NSString *reason = KernelBackendLiveProofFailureReason();
        if (error) *error = KPError(KernelPrimitiveErrorUnproven,
            reason.length
                ? [NSString stringWithFormat:
                    @"live proof has not passed: %@", reason]
                : @"live proof has not passed in this session");
        return NO;
    }
    return YES;
}

static BOOL KPWrapRemoteError(NSError *inner, NSError **error) {
    if (error) {
        *error = KPError(KernelPrimitiveErrorRemote,
            inner.localizedDescription.length
                ? inner.localizedDescription
                : @"the remote operation failed");
    }
    return NO;
}

// MARK: - Arguments

@implementation KernelPrimitiveArgument
- (instancetype)initWithBits:(uint64_t)bits {
    if ((self = [super init])) _bits = bits;
    return self;
}
+ (instancetype)integer:(uint64_t)value {
    return [[self alloc] initWithBits:value];
}
+ (instancetype)object:(uint64_t)address {
    return [[self alloc] initWithBits:address];
}
+ (instancetype)doubleValue:(double)value {
    uint64_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    return [[self alloc] initWithBits:bits];
}
@end

static BOOL KPPackArguments(NSArray<KernelPrimitiveArgument *> *arguments,
                            uint64_t *buffer, NSUInteger capacity,
                            NSUInteger *count, NSError **error) {
    if (arguments.count > capacity) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            [NSString stringWithFormat:
                @"too many arguments (%lu, transport carries %lu)",
                (unsigned long)arguments.count,
                (unsigned long)capacity]);
        return NO;
    }
    for (NSUInteger i = 0; i < arguments.count; ++i) {
        buffer[i] = arguments[i].bits;
    }
    *count = arguments.count;
    return YES;
}

// MARK: - Remote helpers (valid only inside a perform-operation block)

static uint64_t KPClass(RCDuoRemoteContext *remote, const char *name) {
    uint64_t cls = RCDuoRemoteLookupClass(remote, name);
    if (cls) return cls;
    uint64_t str = RCDuoRemoteCreateString(remote, name, NULL);
    if (!str) return 0;
    (void)RCDuoRemoteCallFunction(remote, "NSClassFromString", &str, 1,
                                  &cls, NULL);
    return cls;
}

static BOOL KPRemoteRead64(RCDuoRemoteContext *remote, uint64_t address,
                           uint64_t *bits, NSError **error) {
    uint64_t args[2] = {0, address};
    return RCDuoRemoteCallFunction(remote, "OSAtomicAdd64", args, 2,
                                   bits, error);
}

static BOOL KPRemoteWrite64(RCDuoRemoteContext *remote, uint64_t address,
                            uint64_t bits, NSError **error) {
    uint64_t old = 0;
    if (!KPRemoteRead64(remote, address, &old, error)) return NO;
    uint64_t args[2] = {(uint64_t)(int64_t)((int64_t)bits - (int64_t)old),
                        address};
    uint64_t written = 0;
    if (!RCDuoRemoteCallFunction(remote, "OSAtomicAdd64", args, 2,
                                 &written, error)) return NO;
    uint64_t verify = 0;
    if (!KPRemoteRead64(remote, address, &verify, error)) return NO;
    if (verify != bits) {
        if (error) *error = KPError(KernelPrimitiveErrorVerify,
            @"remote write did not verify when read back");
        return NO;
    }
    return YES;
}

// MARK: - Object messages

BOOL KernelPrimitiveSendMessage(
    uint64_t receiver, NSString *selector,
    NSArray<KernelPrimitiveArgument *> *arguments,
    uint64_t *result, KernelBackendLogBlock logger, NSError **error) {
    if (!receiver || selector.length == 0) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a receiver and a selector are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    uint64_t packed[6] = {0};
    NSUInteger count = 0;
    if (!KPPackArguments(arguments, packed, 6, &count, error)) return NO;
    // Blocks cannot capture a C array by value; capture a pointer to it
    // instead. The callee only reads through the pointer.
    uint64_t *packedArgs = packed;
    __block BOOL ok = NO;
    __block NSError *inner = nil;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t value = 0;
            if (!RCDuoRemoteSendMessage(remote, receiver,
                                        selector.UTF8String,
                                        packedArgs, count, &value, opError)) {
                return NO;
            }
            if (result) *result = value;
            return YES;
        }, logger, &inner);
    ok = ran;
    if (!ok) return KPWrapRemoteError(inner, error);
    return YES;
}

BOOL KernelPrimitiveDispatchToMainThread(
    uint64_t receiver, NSString *selector, uint64_t objectArgument,
    BOOL wait, KernelBackendLogBlock logger, NSError **error) {
    if (!receiver || selector.length == 0) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a receiver and a selector are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t innerSelector =
                RCDuoRemoteLookupSelector(remote, selector.UTF8String);
            if (!innerSelector) {
                if (opError) *opError = KPError(
                    KernelPrimitiveErrorRemote,
                    @"the target did not provide the selector");
                return NO;
            }
            uint64_t args[3] = {innerSelector, objectArgument,
                                wait ? 1 : 0};
            return RCDuoRemoteSendMessage(
                remote, receiver,
                "performSelectorOnMainThread:withObject:waitUntilDone:",
                args, 3, NULL, opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    return YES;
}

// MARK: - Symbol resolution and function calls

BOOL KernelPrimitiveResolveSymbol(
    NSString *symbolName, uint64_t *address,
    KernelBackendLogBlock logger, NSError **error) {
    if (symbolName.length == 0 || !address) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a symbol name and an address output are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t resolved = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t nameObject =
                RCDuoRemoteCreateString(remote, symbolName.UTF8String,
                                        opError);
            if (!nameObject) return NO;
            uint64_t cString = 0;
            if (!RCDuoRemoteSendMessage(remote, nameObject, "UTF8String",
                                        NULL, 0, &cString, opError) ||
                !cString) return NO;
            // RTLD_DEFAULT on Darwin is (void *)-2.
            uint64_t args[2] = {(uint64_t)-2, cString};
            uint64_t value = 0;
            if (!RCDuoRemoteCallFunction(remote, "dlsym", args, 2,
                                         &value, opError)) return NO;
            if (!value) {
                if (opError) *opError = KPError(
                    KernelPrimitiveErrorRemote,
                    [NSString stringWithFormat:
                        @"symbol %@ does not resolve in the target",
                        symbolName]);
                return NO;
            }
            resolved = value;
            return YES;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *address = resolved;
    return YES;
}

BOOL KernelPrimitiveCallFunction(
    NSString *symbolName,
    NSArray<KernelPrimitiveArgument *> *arguments,
    uint64_t *result, KernelBackendLogBlock logger, NSError **error) {
    if (symbolName.length == 0) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a symbol name is required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    uint64_t packed[6] = {0};
    NSUInteger count = 0;
    if (!KPPackArguments(arguments, packed, 6, &count, error)) return NO;
    // Blocks cannot capture a C array by value; capture a pointer to it
    // instead. The callee only reads through the pointer.
    uint64_t *packedArgs = packed;
    __block NSError *inner = nil;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            return RCDuoRemoteCallFunction(remote, symbolName.UTF8String,
                                           packedArgs, count, result, opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    return YES;
}

// MARK: - Remote object construction

BOOL KernelPrimitiveCreateString(
    NSString *string, uint64_t *object,
    KernelBackendLogBlock logger, NSError **error) {
    if (string == nil || !object) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a string and an object output are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t created = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            created = RCDuoRemoteCreateString(remote, string.UTF8String,
                                              opError);
            return created != 0;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *object = created;
    return YES;
}

BOOL KernelPrimitiveCreateIntegerNumber(
    int64_t value, uint64_t *object,
    KernelBackendLogBlock logger, NSError **error) {
    if (!object) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"an object output is required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t created = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t cls = KPClass(remote, "NSNumber");
            if (!cls) {
                if (opError) *opError = KPError(
                    KernelPrimitiveErrorRemote,
                    @"the target did not provide NSNumber");
                return NO;
            }
            uint64_t args[1] = {(uint64_t)value};
            if (!RCDuoRemoteSendMessage(remote, cls,
                                        "numberWithLongLong:",
                                        args, 1, &created, opError) ||
                !created) return NO;
            return YES;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *object = created;
    return YES;
}

BOOL KernelPrimitiveCreateArray(
    NSArray<NSNumber *> *remoteObjects, uint64_t *object,
    KernelBackendLogBlock logger, NSError **error) {
    if (!object) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"an object output is required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t created = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t cls = KPClass(remote, "NSMutableArray");
            if (!cls) {
                if (opError) *opError = KPError(
                    KernelPrimitiveErrorRemote,
                    @"the target did not provide NSMutableArray");
                return NO;
            }
            uint64_t array = 0;
            if (!RCDuoRemoteSendMessage(remote, cls, "array", NULL, 0,
                                        &array, opError) || !array) {
                return NO;
            }
            for (NSNumber *element in remoteObjects) {
                uint64_t args[1] = {element.unsignedLongLongValue};
                if (!RCDuoRemoteSendMessage(remote, array, "addObject:",
                                            args, 1, NULL, opError)) {
                    return NO;
                }
            }
            created = array;
            return YES;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *object = created;
    return YES;
}

// MARK: - Implementation replacement

@implementation KernelIMPChange
@end

/// Resolves class → method → IMP inside one operation block.
/// `methodOut`/`impOut` are filled on success.
static BOOL KPMethodIMP(RCDuoRemoteContext *remote, NSString *className,
                        NSString *selectorName, BOOL classMethod,
                        uint64_t *methodOut, uint64_t *impOut,
                        NSError **error) {
    uint64_t cls = KPClass(remote, className.UTF8String);
    if (!cls) {
        if (error) *error = KPError(KernelPrimitiveErrorRemote,
            [NSString stringWithFormat:
                @"the target did not provide class %@", className]);
        return NO;
    }
    uint64_t target = cls;
    if (classMethod) {
        if (!RCDuoRemoteSendMessage(remote, cls, "class", NULL, 0,
                                    &target, error) || !target) {
            return NO;
        }
    }
    uint64_t selector =
        RCDuoRemoteLookupSelector(remote, selectorName.UTF8String);
    if (!selector) {
        if (error) *error = KPError(KernelPrimitiveErrorRemote,
            [NSString stringWithFormat:
                @"the target did not provide selector %@", selectorName]);
        return NO;
    }
    const char *getter = classMethod
        ? "class_getClassMethod" : "class_getInstanceMethod";
    uint64_t getterArgs[2] = {target, selector};
    uint64_t method = 0;
    if (!RCDuoRemoteCallFunction(remote, getter, getterArgs, 2,
                                 &method, error) || !method) {
        if (error && !*error) *error = KPError(KernelPrimitiveErrorRemote,
            [NSString stringWithFormat:
                @"%@ has no method for %@", className, selectorName]);
        return NO;
    }
    uint64_t imp = 0;
    if (!RCDuoRemoteCallFunction(remote, "method_getImplementation",
                                 &method, 1, &imp, error) || !imp) {
        if (error && !*error) *error = KPError(KernelPrimitiveErrorRemote,
            @"the method has no implementation");
        return NO;
    }
    if (methodOut) *methodOut = method;
    if (impOut) *impOut = imp;
    return YES;
}

static BOOL KPSetIMP(RCDuoRemoteContext *remote, NSString *className,
                     NSString *selectorName, BOOL classMethod,
                     uint64_t newIMP, uint64_t *previousIMP,
                     NSError **error) {
    uint64_t method = 0;
    uint64_t current = 0;
    if (!KPMethodIMP(remote, className, selectorName, classMethod,
                     &method, &current, error)) return NO;
    uint64_t setArgs[2] = {method, newIMP};
    uint64_t old = 0;
    if (!RCDuoRemoteCallFunction(remote, "method_setImplementation",
                                 setArgs, 2, &old, error)) return NO;
    uint64_t verify = 0;
    if (!KPMethodIMP(remote, className, selectorName, classMethod,
                     NULL, &verify, error) || verify != newIMP) {
        if (error) *error = KPError(KernelPrimitiveErrorVerify,
            @"the implementation did not verify after replacement");
        return NO;
    }
    if (previousIMP) *previousIMP = old ? old : current;
    return YES;
}

BOOL KernelPrimitiveMethodImplementation(
    NSString *className, NSString *selectorName, BOOL classMethod,
    uint64_t *implementation, KernelBackendLogBlock logger,
    NSError **error) {
    if (className.length == 0 || selectorName.length == 0 ||
        !implementation) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a class, a selector and an output are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t imp = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            return KPMethodIMP(remote, className, selectorName,
                               classMethod, NULL, &imp, opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *implementation = imp;
    return YES;
}

BOOL KernelPrimitiveReplaceImplementation(
    NSString *className, NSString *selectorName, BOOL classMethod,
    uint64_t replacementIMP, KernelIMPChange **change,
    KernelBackendLogBlock logger, NSError **error) {
    if (className.length == 0 || selectorName.length == 0 ||
        !replacementIMP) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a class, a selector and a replacement are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t previous = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            return KPSetIMP(remote, className, selectorName, classMethod,
                            replacementIMP, &previous, opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    if (change) {
        KernelIMPChange *record = [[KernelIMPChange alloc] init];
        record.className = className;
        record.selectorName = selectorName;
        record.classMethod = classMethod;
        record.originalIMP = previous;
        record.appliedIMP = replacementIMP;
        *change = record;
    }
    return YES;
}

BOOL KernelPrimitiveForceReturnsFalse(
    NSString *className, NSString *selectorName, BOOL classMethod,
    KernelIMPChange **change, KernelBackendLogBlock logger,
    NSError **error) {
    if (className.length == 0 || selectorName.length == 0) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a class and a selector are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    __block uint64_t previous = 0;
    __block uint64_t applied = 0;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            // -[NSObject isProxy] is the canonical always-NO body:
            // same signature shape (object receiver, no arguments,
            // BOOL return) as the predicates recipes gate on.
            uint64_t proxyIMP = 0;
            if (!KPMethodIMP(remote, @"NSObject", @"isProxy", NO,
                             NULL, &proxyIMP, opError)) return NO;
            applied = proxyIMP;
            return KPSetIMP(remote, className, selectorName, classMethod,
                            proxyIMP, &previous, opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    if (change) {
        KernelIMPChange *record = [[KernelIMPChange alloc] init];
        record.className = className;
        record.selectorName = selectorName;
        record.classMethod = classMethod;
        record.originalIMP = previous;
        record.appliedIMP = applied;
        *change = record;
    }
    return YES;
}

BOOL KernelPrimitiveRestoreImplementation(
    KernelIMPChange *change, KernelBackendLogBlock logger,
    NSError **error) {
    if (!change || change.className.length == 0 ||
        change.selectorName.length == 0 || !change.originalIMP) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"a complete change record is required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            return KPSetIMP(remote, change.className, change.selectorName,
                            change.classMethod, change.originalIMP, NULL,
                            opError);
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    return YES;
}

// MARK: - Block memory (slow path)

BOOL KernelPrimitiveReadMemory(
    uint64_t address, NSUInteger length, NSData **data,
    KernelBackendLogBlock logger, NSError **error) {
    if (!address || (address & 7) != 0 || length == 0 ||
        length > 4096 || !data) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"an 8-byte aligned address and 1...4096 bytes are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    NSUInteger padded = (length + 7) & ~7;
    __block NSError *inner = nil;
    __block NSMutableData *buffer =
        [NSMutableData dataWithLength:padded];
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            uint64_t *words = buffer.mutableBytes;
            for (NSUInteger off = 0; off < padded; off += 8) {
                if (!KPRemoteRead64(remote, address + off,
                                    &words[off / 8], opError)) {
                    return NO;
                }
            }
            return YES;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    *data = [buffer subdataWithRange:NSMakeRange(0, length)];
    return YES;
}

BOOL KernelPrimitiveWriteMemory(
    uint64_t address, NSData *data,
    KernelBackendLogBlock logger, NSError **error) {
    if (!address || (address & 7) != 0 || data.length == 0 ||
        data.length > 4096 || (data.length & 7) != 0) {
        if (error) *error = KPError(KernelPrimitiveErrorBadArgument,
            @"an 8-byte aligned address and a multiple-of-eight "
             "length up to 4096 are required");
        return NO;
    }
    if (!KPRequireProven(error)) return NO;
    __block NSError *inner = nil;
    BOOL ran = krw_duo_perform_operation(
        ^BOOL(RCDuoRemoteContext *remote, NSError **opError) {
            const uint64_t *words = data.bytes;
            for (NSUInteger off = 0; off < data.length; off += 8) {
                if (!KPRemoteWrite64(remote, address + off,
                                     words[off / 8], opError)) {
                    return NO;
                }
            }
            return YES;
        }, logger, &inner);
    if (!ran) return KPWrapRemoteError(inner, error);
    return YES;
}
