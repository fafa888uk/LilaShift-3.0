// SPDX-License-Identifier: GPL-3.0-only
//
//  GXCPBitmapCodec.m
//  动态解析 UIImage 私有 CPBitmap 类目，调用前校验方法签名（ABI），
//  签名不符一律拒绝，绝不猜测调用。独立实现，思路致谢 CarCanvas
//  （LinkPass888，GPL-3.0-or-later）。

#import "GXCPBitmapCodec.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

// UIKitCore/UIImage.h 私有类目（运行时动态解析，不链接私有符号）：
// + (id)imageWithContentsOfCPBitmapFile:(id)path flags:(int)flags;
// - (bool)writeToCPBitmapFile:(id)path flags:(int)flags;
typedef id (*GXReadCPBitmapFn)(id, SEL, NSString *, int);
typedef BOOL (*GXWriteCPBitmapFn)(id, SEL, NSString *, int);

static BOOL GXMethodHasSignature(Method method, BOOL reader) {
    if (!method || method_getNumberOfArguments(method) != 4) return NO;
    char *result = method_copyReturnType(method);
    char *path = method_copyArgumentType(method, 2);
    char *flags = method_copyArgumentType(method, 3);
    BOOL valid = result && path && flags && path[0] == '@'
        && strcmp(flags, "i") == 0;
    valid = valid && (reader ? result[0] == '@'
                             : (strcmp(result, "B") == 0
                                || strcmp(result, "c") == 0));
    free(result);
    free(path);
    free(flags);
    return valid;
}

static void GXCPBitmapError(NSError **error, NSInteger code, NSString *message) {
    if (error) {
        *error = [NSError errorWithDomain:@"GXCPBitmapCodec" code:code
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
}

BOOL GXCPBitmapWriterIsAvailable(void) {
    SEL selector = NSSelectorFromString(@"writeToCPBitmapFile:flags:");
    return GXMethodHasSignature(
        class_getInstanceMethod(UIImage.class, selector), NO);
}

BOOL GXCPBitmapWriteImage(CGImageRef image, NSURL *path, NSError **error) {
    if (error) *error = nil;
    if (!image || !path.isFileURL || path.path.length == 0) {
        GXCPBitmapError(error, 1, @"No image or local destination to write.");
        return NO;
    }
    SEL selector = NSSelectorFromString(@"writeToCPBitmapFile:flags:");
    Method method = class_getInstanceMethod(UIImage.class, selector);
    if (!GXMethodHasSignature(method, NO)) {
        GXCPBitmapError(error, 3,
            @"The system CPBitmap writer is absent or has an unsupported signature.");
        return NO;
    }
    @try {
        UIImage *uiImage = [UIImage imageWithCGImage:image];
        GXWriteCPBitmapFn write = (GXWriteCPBitmapFn)method_getImplementation(method);
        BOOL ok = uiImage && write(uiImage, selector, path.path, 1);
        if (!ok) {
            GXCPBitmapError(error, 5, @"The system refused to write the CPBitmap.");
        }
        return ok;
    } @catch (NSException *exception) {
        GXCPBitmapError(error, 6, exception.reason ?: @"CPBitmap write failed.");
        return NO;
    }
}

CGImageRef GXCPBitmapCopyImage(NSURL *path, NSError **error) {
    if (error) *error = nil;
    if (!path.isFileURL || path.path.length == 0) {
        GXCPBitmapError(error, 7, @"No local CPBitmap to read.");
        return NULL;
    }
    SEL selector = NSSelectorFromString(@"imageWithContentsOfCPBitmapFile:flags:");
    Method method = class_getClassMethod(UIImage.class, selector);
    if (!GXMethodHasSignature(method, YES)) {
        GXCPBitmapError(error, 8,
            @"The system CPBitmap reader is absent or has an unsupported signature.");
        return NULL;
    }
    @try {
        GXReadCPBitmapFn read = (GXReadCPBitmapFn)method_getImplementation(method);
        id decoded = read(UIImage.class, selector, path.path, 0);
        if (![decoded isKindOfClass:UIImage.class]
            || ![(UIImage *)decoded CGImage]) {
            GXCPBitmapError(error, 9, @"The system could not decode the CPBitmap.");
            return NULL;
        }
        return CGImageRetain([(UIImage *)decoded CGImage]);
    } @catch (NSException *exception) {
        GXCPBitmapError(error, 10, exception.reason ?: @"CPBitmap read failed.");
        return NULL;
    }
}
