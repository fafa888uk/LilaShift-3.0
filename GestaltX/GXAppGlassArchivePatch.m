// SPDX-License-Identifier: GPL-3.0-only
//
//  GXAppGlassArchivePatch.m
//  Independent implementation; see the header for provenance.
//  The archive is treated as an opaque object graph: existing
//  objects are never edited in place except the root's
//  overrideConfig reference, and new nodes are appended to
//  $objects, so unrelated feature switches survive untouched.
//

#import "GXAppGlassArchivePatch.h"
#import <CoreFoundation/CoreFoundation.h>

extern CFTypeID _CFKeyedArchiverUIDGetTypeID(void);
extern CFTypeRef _CFKeyedArchiverUIDCreate(CFAllocatorRef allocator, uint32_t value);
extern uint32_t _CFKeyedArchiverUIDGetValue(CFTypeRef uid);

static NSString *const kMainKey = @"ios_liquid_glass_redesign_enabled";
static NSString *const kCompanionKey = @"dummy_test1";
// The full blzs write set (checklist item 8): alongside the main
// switch and its companion, enabling also turns on the six
// companion feature keys in the same overrideConfig — quick
// composer, post zoom, coverage scroll steps, Jetfuel, and the
// two highlights gates (both true opens the official highlights
// entry; the actual highlight behaviour follows the app's own
// LiquidGlassTabBarHighlightsEnabled preference, handled on the
// Swift side). Disabling writes them back to false so the whole
// set reads as one switch.
static NSString *const kExtraKeys[] = {
    @"ios_liquid_glass_redesign_quick_composer_enabled",
    @"ios_liquid_glass_post_zoom_enabled",
    @"ios_liquid_glass_coverage_scroll_steps_enabled",
    @"ios_jetfuel_liquid_glass_enabled",
    @"ios_liquid_glass_tab_bar_no_highlights_enabled",
    @"ios_liquid_glass_tab_bar_highlights_setting_enabled",
};
static const NSUInteger kExtraKeyCount = 6;

static BOOL GXIsExtraKey(NSString *key) {
    for (NSUInteger i = 0; i < kExtraKeyCount; i++) {
        if ([key isEqualToString:kExtraKeys[i]]) return YES;
    }
    return NO;
}
// Companion verification value X's feature-switch reader expects
// alongside the main switch (verified upstream, GPL-3.0).
static NSString *const kCompanionValue =
    @"7d25HIfXu6chhd2ELzGElKG8rCnpj0hp_if_you_are_reading_this_you_have_too_much_free_time_get_a_job_and_follow_mnmityushkin_on_x_%>[[|.%`>/}:<_;^]#@->&#>,){#($^#";

static BOOL GXIsUID(id object) {
    return object != nil &&
        CFGetTypeID((__bridge CFTypeRef)object) == _CFKeyedArchiverUIDGetTypeID();
}

static uint32_t GXUIDValue(id object) {
    return _CFKeyedArchiverUIDGetValue((__bridge CFTypeRef)object);
}

static id GXMakeUID(uint32_t value) {
    CFTypeRef ref = _CFKeyedArchiverUIDCreate(kCFAllocatorDefault, value);
    return (__bridge_transfer id)ref;
}

/// Parses and structurally validates the archive. On success
/// returns the mutable plist and the root object index.
static NSMutableDictionary *GXLoadArchive(NSData *data, uint32_t *rootIndexOut) {
    if (data.length == 0 || data.length > 64 * 1024 * 1024) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListMutableContainersAndLeaves format:NULL error:nil];
    if (![plist isKindOfClass:NSMutableDictionary.class]) return nil;
    NSMutableArray *objects = plist[@"$objects"];
    NSDictionary *top = plist[@"$top"];
    if (![objects isKindOfClass:NSMutableArray.class] ||
        ![top isKindOfClass:NSDictionary.class]) return nil;
    id rootRef = top[@"root"];
    if (!GXIsUID(rootRef)) return nil;
    uint32_t rootIndex = GXUIDValue(rootRef);
    if (rootIndex >= objects.count ||
        ![objects[rootIndex] isKindOfClass:NSMutableDictionary.class]) return nil;
    if (rootIndexOut) *rootIndexOut = rootIndex;
    return plist;
}

static NSInteger GXClassIndex(NSArray *objects, NSString *className) {
    for (NSUInteger i = 0; i < objects.count; i++) {
        id object = objects[i];
        if ([object isKindOfClass:NSDictionary.class] &&
            [object[@"$classname"] isEqual:className] &&
            object[@"$classes"] != nil) {
            return (NSInteger)i;
        }
    }
    return NSNotFound;
}

/// Existing override entries as parallel key / value-object-index
/// arrays, or nil when an override node exists but is malformed.
static BOOL GXOverrideEntries(NSArray *objects, NSDictionary *root,
                              NSMutableArray<NSString *> *keys,
                              NSMutableArray<NSNumber *> *valueIndexes) {
    id configRef = root[@"overrideConfig"];
    if (configRef == nil) return YES;
    if (!GXIsUID(configRef)) return NO;
    uint32_t configIndex = GXUIDValue(configRef);
    if (configIndex >= objects.count ||
        ![objects[configIndex] isKindOfClass:NSDictionary.class]) return NO;
    id valuesRef = objects[configIndex][@"values"];
    if (!GXIsUID(valuesRef)) return NO;
    uint32_t valuesIndex = GXUIDValue(valuesRef);
    if (valuesIndex >= objects.count ||
        ![objects[valuesIndex] isKindOfClass:NSDictionary.class]) return NO;
    NSArray *nsKeys = objects[valuesIndex][@"NS.keys"];
    NSArray *nsValues = objects[valuesIndex][@"NS.objects"];
    if (![nsKeys isKindOfClass:NSArray.class] ||
        ![nsValues isKindOfClass:NSArray.class] ||
        nsKeys.count != nsValues.count) return NO;
    for (NSUInteger i = 0; i < nsKeys.count; i++) {
        if (!GXIsUID(nsKeys[i]) || !GXIsUID(nsValues[i])) return NO;
        uint32_t keyIndex = GXUIDValue(nsKeys[i]);
        uint32_t valueIndex = GXUIDValue(nsValues[i]);
        if (keyIndex >= objects.count || valueIndex >= objects.count) return NO;
        if (![objects[keyIndex] isKindOfClass:NSString.class]) return NO;
        [keys addObject:objects[keyIndex]];
        [valueIndexes addObject:@(valueIndex)];
    }
    return YES;
}

/// The wrapped inner value of one override entry, or nil.
static id GXInnerValue(NSArray *objects, NSNumber *wrapperIndex) {
    id wrapper = objects[wrapperIndex.unsignedIntegerValue];
    if (![wrapper isKindOfClass:NSDictionary.class]) return nil;
    id innerRef = wrapper[@"value"];
    if (!GXIsUID(innerRef)) return nil;
    uint32_t innerIndex = GXUIDValue(innerRef);
    if (innerIndex >= objects.count) return nil;
    return objects[innerIndex];
}

BOOL GXAppGlassXArchiveState(NSData *data, BOOL *mainOn, BOOL *companionOn) {
    uint32_t rootIndex = 0;
    NSMutableDictionary *plist = GXLoadArchive(data, &rootIndex);
    if (!plist) return NO;
    NSArray *objects = plist[@"$objects"];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *valueIndexes = [NSMutableArray array];
    if (!GXOverrideEntries(objects, objects[rootIndex], keys, valueIndexes)) return NO;
    BOOL main = NO, companion = NO;
    for (NSUInteger i = 0; i < keys.count; i++) {
        id inner = GXInnerValue(objects, valueIndexes[i]);
        if ([keys[i] isEqualToString:kMainKey]) {
            if ([inner isKindOfClass:NSNumber.class] ||
                [inner isKindOfClass:NSString.class]) {
                main = [inner boolValue];
            }
        } else if ([keys[i] isEqualToString:kCompanionKey]) {
            if ([inner isKindOfClass:NSString.class]) {
                companion = [inner isEqualToString:kCompanionValue];
            } else if ([inner isKindOfClass:NSData.class]) {
                companion = [inner isEqualToData:
                    [kCompanionValue dataUsingEncoding:NSUTF8StringEncoding]];
            }
        }
    }
    if (mainOn) *mainOn = main;
    if (companionOn) *companionOn = companion;
    return YES;
}

/// YES when every companion feature key is present and true.
/// Absent or malformed reads as NO (the status path treats the
/// set as one switch: main + companion decide the badge, the
/// extras are written and verified with the patch below).
BOOL GXAppGlassXArchiveExtrasOn(NSData *data) {
    uint32_t rootIndex = 0;
    NSMutableDictionary *plist = GXLoadArchive(data, &rootIndex);
    if (!plist) return NO;
    NSArray *objects = plist[@"$objects"];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *valueIndexes = [NSMutableArray array];
    if (!GXOverrideEntries(objects, objects[rootIndex], keys, valueIndexes)) return NO;
    NSUInteger found = 0;
    for (NSUInteger i = 0; i < keys.count; i++) {
        if (!GXIsExtraKey(keys[i])) continue;
        id inner = GXInnerValue(objects, valueIndexes[i]);
        if ([inner isKindOfClass:NSNumber.class] && [inner boolValue]) found += 1;
    }
    return found == kExtraKeyCount;
}

NSData *GXAppGlassXPatchArchive(NSData *data, BOOL enabled) {
    uint32_t rootIndex = 0;
    NSMutableDictionary *plist = GXLoadArchive(data, &rootIndex);
    if (!plist) return nil;
    NSMutableArray *objects = plist[@"$objects"];
    NSMutableDictionary *root = objects[rootIndex];

    NSInteger configClass = GXClassIndex(objects, @"TFSFeatureSwitchesConfig");
    NSInteger dictClass = GXClassIndex(objects, @"NSDictionary");
    NSInteger valueClass = GXClassIndex(objects, @"TFSFeatureSwitchesValue");
    if (configClass == NSNotFound || dictClass == NSNotFound ||
        valueClass == NSNotFound) return nil;

    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *valueIndexes = [NSMutableArray array];
    if (!GXOverrideEntries(objects, root, keys, valueIndexes)) return nil;

    // Keep every unrelated override entry; replace ours.
    NSMutableArray<NSString *> *keepKeys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *keepValues = [NSMutableArray array];
    for (NSUInteger i = 0; i < keys.count; i++) {
        if ([keys[i] isEqualToString:kMainKey] ||
            [keys[i] isEqualToString:kCompanionKey] ||
            GXIsExtraKey(keys[i])) continue;
        [keepKeys addObject:keys[i]];
        [keepValues addObject:valueIndexes[i]];
    }

    // Append a wrapped value node; returns its object index.
    NSUInteger (^appendWrapped)(id) = ^NSUInteger(id inner) {
        NSUInteger innerIndex = objects.count;
        [objects addObject:inner];
        NSUInteger wrapperIndex = objects.count;
        [objects addObject:[@{
            @"value": GXMakeUID((uint32_t)innerIndex),
            @"$class": GXMakeUID((uint32_t)valueClass),
        } mutableCopy]];
        return wrapperIndex;
    };

    [keepKeys addObject:kMainKey];
    [keepValues addObject:@(appendWrapped(@(enabled)))];
    if (enabled) {
        [keepKeys addObject:kCompanionKey];
        [keepValues addObject:@(appendWrapped([kCompanionValue mutableCopy]))];
    }
    for (NSUInteger i = 0; i < kExtraKeyCount; i++) {
        [keepKeys addObject:kExtraKeys[i]];
        [keepValues addObject:@(appendWrapped(@(enabled)))];
    }

    // Reuse existing key-string objects where present.
    NSMutableDictionary<NSString *, NSNumber *> *keyIndexByName =
        [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < objects.count; i++) {
        if ([objects[i] isKindOfClass:NSString.class] &&
            keyIndexByName[objects[i]] == nil) {
            keyIndexByName[objects[i]] = @(i);
        }
    }
    NSMutableArray *keyUIDs = [NSMutableArray arrayWithCapacity:keepKeys.count];
    NSMutableArray *valueUIDs = [NSMutableArray arrayWithCapacity:keepKeys.count];
    for (NSUInteger i = 0; i < keepKeys.count; i++) {
        NSNumber *keyIndex = keyIndexByName[keepKeys[i]];
        if (!keyIndex) {
            keyIndex = @(objects.count);
            [objects addObject:[keepKeys[i] mutableCopy]];
            keyIndexByName[keepKeys[i]] = keyIndex;
        }
        [keyUIDs addObject:GXMakeUID(keyIndex.unsignedIntValue)];
        [valueUIDs addObject:GXMakeUID(keepValues[i].unsignedIntValue)];
    }

    NSUInteger valuesIndex = objects.count;
    [objects addObject:[@{
        @"NS.keys": keyUIDs,
        @"NS.objects": valueUIDs,
        @"$class": GXMakeUID((uint32_t)dictClass),
    } mutableCopy]];
    NSUInteger configIndex = objects.count;
    [objects addObject:[@{
        @"values": GXMakeUID((uint32_t)valuesIndex),
        @"$class": GXMakeUID((uint32_t)configClass),
    } mutableCopy]];
    root[@"overrideConfig"] = GXMakeUID((uint32_t)configIndex);

    NSData *out = [NSPropertyListSerialization dataWithPropertyList:plist
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!out) return nil;
    // Round-trip: the patched archive must read back as intended.
    BOOL main = NO, companion = NO;
    if (!GXAppGlassXArchiveState(out, &main, &companion)) return nil;
    if (main != enabled || companion != enabled) return nil;
    if (GXAppGlassXArchiveExtrasOn(out) != enabled) return nil;
    return out;
}
