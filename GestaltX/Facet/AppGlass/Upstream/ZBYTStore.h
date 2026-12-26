//
//  ZBYTStore.h
//  YouTube (com.google.ios.youtube) liquid glass data layer.
//
//  LilaShift port (2026-12-26, checklist item 17): source is
//  blzs Glass Assistant's YouTubeGlassStore (itself a port of
//  VincentGan260/GlassForSlabs ZBYouTubeStore, GPL-3.0-or-later);
//  keys/paths/write algorithm unchanged, container location and
//  granting via LilaShift's ZBGlassCompat. Player components
//  only — see ZBYTStore.m. This file is GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>
#import "ZBGlassCompat.h"
NS_ASSUME_NONNULL_BEGIN
NSDictionary *ZBYTDiscover(void);
NSDictionary *ZBYTInspect(NSString *container);
NSDictionary *ZBYTSetEnabled(NSString *container, BOOL enabled);
NSDictionary *ZBYTRestoreOriginal(NSString *container);
NSString *ZBYTBackupRoot(void);
NS_ASSUME_NONNULL_END
