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
#import "Facet/Access/StatusBar.h"

// Splork transplant (2026-12-22, GPL-3.0): unified MobileGestalt cache
// token + R/W helpers. See GestaltX/Splork/ and THIRD_PARTY_NOTICES.md.
#import "Splork/CacheTokenAccess.h"
#import "Splork/GXMGTokenAccess.h"

// Duo full-screen adaptation: CoreServicesStore validation.
#import "GXDuoStoreChecksum.h"

// App Liquid Glass: X feature-switch archive patch.
#import "GXAppGlassArchivePatch.h"

// CarPlay 壁纸：系统 CPBitmap 编解码（压缩缓存必须走系统读写器）。
#import "GXCPBitmapCodec.h"
