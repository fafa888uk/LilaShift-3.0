// SPDX-License-Identifier: GPL-3.0-only
#import "GXSandboxToken.h"
#import "GXCustomizationAccess.h"
#import "GXHotd0gAccess.h"
#import "worse_query.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>

const int64_t GXSandboxTokenLeaseHandle = INT64_MAX;

// LilaShift adaptation (60000009, D-02): upstream GestaltX stores its
// tokens under "GestaltX.sandboxTokens.v1"; LilaShift's Facet token UI
// has always stored imported tokens under "Facet.sandboxTokens.v1".
// Both layers must see the SAME saved set — one paste in the Facet UI
// feeds the GX lease layer too — so this port reads and writes the
// Facet key instead.
static NSString *const GXSandboxTokensDefaultsKey = @"Facet.sandboxTokens.v1";
static NSString *const GXSandboxHelperTokenDefaultsKey = @"GestaltX.helperToken.v1";

static NSLock *GXTokenLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

static NSMutableSet<NSString *> *gConsumedRoots;
static BOOL gHelperActivatedThisSession;

static void GXTokenLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void GXTokenLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    NSString *tagged = [@"[token] " stringByAppendingString:message];
    NSLog(@"%@", tagged);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"GestaltX.worse_query.log"
                                                      object:nil userInfo:@{@"message": tagged}];
}

static NSString *GXTokenNormalizePath(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length) return @"";
    NSString *p = [path stringByStandardizingPath];
    while (p.length > 1 && [p hasSuffix:@"/"]) p = [p substringToIndex:p.length - 1];
    if ([p hasPrefix:@"/var/"]) p = [@"/private" stringByAppendingString:p];
    return p.length ? p : @"";
}

static NSString *GXTokenExtractPath(NSString *token) {
    NSArray<NSString *> *parts = [token componentsSeparatedByString:@";"];
    NSString *candidate = parts.lastObject;
    if (!candidate) return nil;
    candidate = [candidate stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [candidate hasPrefix:@"/"] ? GXTokenNormalizePath(candidate) : nil;
}

static int64_t GXTokenConsume(NSString *token) {
    if (!token.length) return -1;
    static int64_t (*consume)(const char *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ consume = (int64_t (*)(const char *))dlsym(RTLD_DEFAULT, "sandbox_extension_consume"); });
    if (!consume) return -1;
    return consume(token.UTF8String);
}

static NSString *GXTokenIssue(NSString *path) {
    if (!path.length) return nil;
    static char *(*issue)(const char *, const char *, uint32_t);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ issue = (char *(*)(const char *, const char *, uint32_t))dlsym(RTLD_DEFAULT, "sandbox_extension_issue_file"); });
    if (!issue) return nil;
    char *raw = issue("com.apple.app-sandbox.read-write", path.fileSystemRepresentation, 0);
    if (!raw) return nil;
    NSString *token = [NSString stringWithUTF8String:raw];
    free(raw);
    return token.length ? token : nil;
}

static NSArray<NSString *> *GXTokenSavedStrings(void) {
    NSArray *array = [NSUserDefaults.standardUserDefaults stringArrayForKey:GXSandboxTokensDefaultsKey];
    return array ?: @[];
}

@implementation GXSandboxToken

+ (void)initialize {
    if (self != GXSandboxToken.class) return;
    gConsumedRoots = [NSMutableSet new];
}

+ (NSArray<NSString *> *)activeTokenPaths {
    [GXTokenLock() lock];
    NSArray<NSString *> *paths = [gConsumedRoots.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [GXTokenLock() unlock];
    return paths;
}

+ (NSArray<NSString *> *)savedTokenStrings {
    return GXTokenSavedStrings();
}

+ (NSArray<NSString *> *)helperRoots {
    return @[
        @"/private/var/mobile/Containers/Data/Application",
        @"/private/var/mobile/Media",
        @"/private/var/mobile/Library",
    ];
}

+ (BOOL)hasTokenCoverageForPath:(NSString *)path {
    if ([self isUnsandboxed]) return YES;
    NSString *target = GXTokenNormalizePath(path);
    if (!target.length) return NO;
    [GXTokenLock() lock];
    NSArray<NSString *> *roots = gConsumedRoots.allObjects;
    [GXTokenLock() unlock];
    for (NSString *root in roots) {
        if ([root isEqualToString:@"/"]) return YES;
        if ([target isEqualToString:root] || [target hasPrefix:[root stringByAppendingString:@"/"]]) return YES;
    }
    return NO;
}

+ (void)recordConsumedToken:(NSString *)token {
    NSString *path = GXTokenExtractPath(token);
    if (!path.length) return;
    [GXTokenLock() lock];
    [gConsumedRoots addObject:path];
    [GXTokenLock() unlock];
}

+ (void)consumeSavedTokens {
    NSArray<NSString *> *saved = GXTokenSavedStrings();
    if (!saved.count) return;
    NSUInteger consumed = 0;
    for (NSString *raw in saved) {
        if (GXTokenConsume(raw) >= 0) {
            [self recordConsumedToken:raw];
            consumed++;
        }
    }
    if (consumed) GXTokenLog(@"loaded %lu saved token(s), paths=%@", (unsigned long)consumed, [self activeTokenPaths]);
}

+ (NSDictionary<NSString *,id> *)importTokens:(NSString *)raw {
    NSMutableArray<NSString *> *candidates = [NSMutableArray new];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length) [candidates addObject:trimmed];
    }
    NSMutableArray<NSString *> *validTokens = [GXTokenSavedStrings() mutableCopy];
    NSMutableArray<NSString *> *paths = [NSMutableArray new];
    NSInteger consumed = 0;
    for (NSString *token in candidates) {
        if (GXTokenConsume(token) >= 0) {
            consumed++;
            [self recordConsumedToken:token];
            NSString *path = GXTokenExtractPath(token);
            if (path.length && ![paths containsObject:path]) [paths addObject:path];
            if (![validTokens containsObject:token]) [validTokens addObject:token];
        }
    }
    if (consumed > 0) {
        [NSUserDefaults.standardUserDefaults setObject:validTokens forKey:GXSandboxTokensDefaultsKey];
        GXTokenLog(@"imported %ld token(s), paths=%@", (long)consumed, paths);
    }
    return @{@"consumed": @(consumed), @"paths": paths};
}

+ (void)clearImportedTokens {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:GXSandboxTokensDefaultsKey];
    [GXTokenLock() lock];
    [gConsumedRoots removeAllObjects];
    [GXTokenLock() unlock];
    GXTokenLog(@"cleared imported tokens");
}

+ (NSString *)lastHelperToken {
    return [NSUserDefaults.standardUserDefaults stringForKey:GXSandboxHelperTokenDefaultsKey] ?: @"";
}

+ (void)setLastHelperToken:(NSString *)token {
    if (!token.length) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:GXSandboxHelperTokenDefaultsKey];
        [GXTokenLock() lock];
        gHelperActivatedThisSession = NO;
        [GXTokenLock() unlock];
    } else {
        [NSUserDefaults.standardUserDefaults setObject:token forKey:GXSandboxHelperTokenDefaultsKey];
    }
}

+ (BOOL)isHelperActivatedThisSession {
    [GXTokenLock() lock];
    BOOL active = gHelperActivatedThisSession;
    [GXTokenLock() unlock];
    return active;
}

+ (BOOL)isUnsandboxed {
    static BOOL result;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int fd = open("/private/var/mobile", O_RDONLY | O_DIRECTORY);
        if (fd >= 0) { close(fd); result = YES; }
    });
    return result;
}

+ (NSDictionary<NSString *,id> *)activateHelper {
    NSMutableArray<NSString *> *tokens = [NSMutableArray new];
    NSMutableArray<NSString *> *paths = [NSMutableArray new];
    NSMutableArray<NSString *> *errors = [NSMutableArray new];
    for (NSString *root in [self helperRoots]) {
        NSString *resolved = GXTokenNormalizePath(root);
        int64_t lease = -1;
        if (![self hasTokenCoverageForPath:resolved]) {
            lease = [GXCustomizationAccess acquirePath:resolved];
            if (lease < 0) {
                [errors addObject:[NSString stringWithFormat:@"%@: %@", root, [GXHotd0gAccess descriptionForError:lease]]];
                continue;
            }
        }
        @try {
            NSString *token = GXTokenIssue(resolved);
            if (!token.length) {
                [errors addObject:[NSString stringWithFormat:@"%@: could not issue token", root]];
                continue;
            }
            if (GXTokenConsume(token) < 0) {
                [errors addObject:[NSString stringWithFormat:@"%@: issued token could not be consumed", root]];
                continue;
            }
            [self recordConsumedToken:token];
            [tokens addObject:token];
            [paths addObject:resolved];
        } @finally {
            if (lease >= 0) worse_query_release(lease);
        }
    }
    NSString *combined = [tokens componentsJoinedByString:@"\n"];
    if (combined.length) {
        self.lastHelperToken = combined;
        [GXTokenLock() lock];
        gHelperActivatedThisSession = YES;
        [GXTokenLock() unlock];
        GXTokenLog(@"helper issued %lu token(s), paths=%@", (unsigned long)tokens.count, paths);
    } else if (errors.count) {
        GXTokenLog(@"helper failed: %@", [errors componentsJoinedByString:@"; "]);
    }
    return @{@"tokens": tokens, @"paths": paths, @"errors": errors, @"combined": combined};
}

@end
