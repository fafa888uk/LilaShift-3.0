// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheTokenAccess.h
//  Splork
//
//  LilaShift port note (2026-12-22): the MobileGestalt cache R/W actions
//  below were staged from huami1314/splork (commit 316686f). Token
//  acquisition delegates to the GestaltX 1.2.0 backend imported
//  alongside this file (GXMGTokenAccess + GXHotd0gAccess, GPL-3.0,
//  huami1314/GestaltX build 12222100, imported under the user's explicit
//  approval), replacing the earlier hd_grant_path() adapter. See
//  THIRD_PARTY_NOTICES.md (splork entry) for full attribution.
//
//  Unified MobileGestalt cache access. The final target is always the
//  same type3 sandbox extension: com.apple.app-sandbox.read-write over
//  .../systemgroup.com.apple.mobilegestaltcache/Library/Caches,
//  obtained by GXMGTokenAccess using only an ordinary signed App Group:
//
//  iOS <= 27.2: symlink the App Group's Library/Caches to the
//               MobileGestalt Caches directory, then issue class 7 /
//               part 3 with type3 flags (0x8100000000) and consume the
//               returned scope.
//
//  iOS 27.3+:   the App Group parent directory is granted through the
//               hotd0g backend (direct bookmark first, then the
//               PhotosFileProvider traversal / LocalStorage fid
//               channels), then a single-App-Group race (class 7 /
//               part 3, flags 0xA300000000) swaps the App Group
//               container root to a symlink pointing at the
//               MobileGestalt container after verify and before token
//               encoding. No private entitlements; the hotd0g
//               connection additionally needs
//               com.apple.developer.siri in the signing profile or the
//               VoiceShortcuts mach-lookup exception (the latter is
//               declared in the app entitlements).
//
//  Both paths produce the same handle: com.apple.app-sandbox.read-write over
//  .../systemgroup.com.apple.mobilegestaltcache/Library/Caches.

#ifndef CacheTokenAccess_h
#define CacheTokenAccess_h

#import <Foundation/Foundation.h>

NSDictionary *hd_cache_read_info(void);
NSDictionary *hd_cache_rw_test(void);
NSDictionary *hd_cache_write_region(NSString *code);
NSDictionary *hd_cache_restore_backup(void);

#endif /* CacheTokenAccess_h */
