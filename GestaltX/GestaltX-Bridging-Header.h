// SPDX-License-Identifier: GPL-3.0-only
//
//  GestaltX-Bridging-Header.h
//  GestaltX
//
//  Use this file to import your target's public headers that you would like to expose to Swift.
//  Product builds import only interfaces used by the sandboxed app.

#include "worse_query.h"

#import "GXEntitlementsReader.h"

#import "GXMobileGestaltImage.h"

#import "GXLiveGestaltProbe.h"

#import "GXDeviceIdentity.h"
#import "GXCustomizationAccess.h"
#import "GXLaunchServicesDatabase.h"

// Facet transplant (v0.2.3, GPL-3.0): hotd0g access shim + status-bar
// override blob builder. See GestaltX/Facet/ and THIRD_PARTY_NOTICES.md.
#import "Facet/Access/Hotd0gShim.h"
#import "Facet/AppGlass/Vendor/LilaZstd.h"
#import "Facet/Access/StatusBar.h"

// Facet transplant (v0.4.12, GPL-3.0): on-device TrueType subsetter with
// font-editor transforms (FacetFontSubset) and the system-font identity
// / metrics patcher (FontPatcher). Pure computation only — the KRW
// write channel that installs prepared fonts into the system slots is
// NOT ported; the Swift bridge and its apply-channel declaration live
// in GestaltX/Facet/Core/FacetFontEngine.swift.
#import "Facet/Core/FacetFontSubset.h"
#import "Facet/Core/FontPatcher.h"

// Splork transplant (2026-12-22, GPL-3.0): GestaltX 1.2.0's unified
// MobileGestalt cache token route — the access layer the formal
// read/write paths use. The splork PoC's CacheTokenAccess actions
// header is deliberately NOT exposed to Swift: its hd_cache_* entry
// points were the PoC experiment page's own wiring (a hand-maintained
// annotation layer), not GestaltX's structure, and no Swift code may
// call them directly. The vendored CacheTokenAccess.{h,m} stays in
// the tree as part of the splork port but is unreachable from Swift.
// See GestaltX/Splork/ and THIRD_PARTY_NOTICES.md.
#import "Splork/GXMGTokenAccess.h"

// GestaltX 1.2.4 imported-token channel (restored in 60000009, D-02):
// GXCustomizationAccess returns its sentinel lease when an imported
// token already covers a path. Swift only needs consumeSavedTokens
// at launch; the token store itself is shared with the Facet layer
// (see the key note in GXSandboxToken.m).
#import "Splork/GXSandboxToken.h"

// Duo full-screen adaptation: CoreServicesStore validation.
#import "GXDuoStoreChecksum.h"

// App Liquid Glass: X feature-switch archive patch.
#import "GXAppGlassArchivePatch.h"

// AppGlass upstream port (2026-12-26, GPL-3.0-or-later):
// GlassForSlabs' Aweme five-point writer (from GlassAssistant),
// retargeted at Douyin, plus its ZB compatibility layer over
// Facet's Hotd0gShim. See GestaltX/Facet/AppGlass/Upstream/ and
// THIRD_PARTY_NOTICES.md.
#import "Facet/AppGlass/Upstream/ZBGlassCompat.h"
#import "Facet/AppGlass/Upstream/ZBTikTokStore.h"
#import "Facet/AppGlass/Upstream/ZBQQStore.h"
#import "Facet/AppGlass/Upstream/ZBXHSStore.h"
#import "Facet/AppGlass/Upstream/ZBDPStore.h"
#import "Facet/AppGlass/Upstream/ZBJDStore.h"
#import "Facet/AppGlass/Upstream/ZBYTStore.h"

// CarPlay 壁纸：系统 CPBitmap 编解码（压缩缓存必须走系统读写器）。
#import "GXCPBitmapCodec.h"

// Experimental kernel channel (milestone 1): Swift sees only the
// LilaShift facade over the vendored kernel backend and its
// remote-call session — never the vendored internals directly.
// See KernelChannel/ and Vendor/VENDORED-MANIFEST.md.
#import "../KernelChannel/KernelBackend.h"
#import "../KernelChannel/KernelPrimitives.h"
