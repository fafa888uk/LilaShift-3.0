// SPDX-License-Identifier: GPL-3.0-only
//
//  GXAppGlassArchivePatch.h
//  Reads and patches the overrideConfig node inside X's
//  TFSFeatureSwitches NSKeyedArchiver archive, preserving every
//  other object in the archive. Format facts (archive location,
//  overrideConfig priority, the main switch key and its companion
//  verification value) were cross-checked 2026-12-20 against
//  GlassForSlabs by VincentGan260 (GPL-3.0) and LiquidGlassHelper
//  by zhosix (GPL-3.0); see THIRD_PARTY_NOTICES.md. This is an
//  independent implementation; unknown structures are refused.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Reads the main switch and companion-value state from an X
/// feature-switch archive. Returns NO when the archive structure
/// is not the verified NSKeyedArchiver layout.
BOOL GXAppGlassXArchiveState(NSData *data, BOOL *mainOn, BOOL *companionOn);

/// Returns a patched copy of the archive with the main switch set
/// to `enabled` (companion value written when enabling, removed
/// when disabling), preserving all other override entries.
/// Since the 2026-12-26 write-set completion (checklist item 8)
/// the patch also writes the six companion feature keys from
/// the blzs set (quick composer, post zoom, coverage scroll
/// steps, Jetfuel, no-highlights, highlights setting) to the
/// same `enabled` value. Returns nil when the structure is
/// unknown; never guesses.
NSData * _Nullable GXAppGlassXPatchArchive(NSData *data, BOOL enabled);

/// YES when all six companion feature keys are present and true.
BOOL GXAppGlassXArchiveExtrasOn(NSData *data);

NS_ASSUME_NONNULL_END
