// SPDX-License-Identifier: GPL-3.0-only
//
//  KeyCatalogSystem.swift
//  Line F2 batches S-16 / S-17 / S-18: Photos (21 keys,
//  com.apple.mobileslideshow), Settings + Phone + Developer
//  (46 keys) and the remaining system groups (49 keys: Demo
//  Mode, Gestures, Dynamic Island, Hardware Buttons, Lock
//  Screen, Notifications, Spotlight, Diagnostics, Animations,
//  Alerts, Writing Direction, Wi-Fi, Call History,
//  Experimental), extracted key-by-key from the GPL-3.0 source
//  catalog (see THIRD_PARTY_NOTICES, key-batch catalog entry).
//  Keys already in the SpringBoard catalog were skipped, as
//  were the whole 27.3 experimental segment (DesignLibrary
//  glass, Control Center icon layout, glass / Control Center
//  diagnostics — that segment's non-27.3 remainder is zero:
//  every Glass Debug and Control Center Debug key in the
//  source sits inside the 27.3 segment).

import Foundation

extension KeyCatalog {
    static let systemEntries: [KeyCatalogEntry] = [

        // Settings
        KeyCatalogEntry(key: "kInternalPreferencesLoadsAllSettingsBundles", domain: .preferences, group: "Settings", titleKey: "Load all settings bundles", detailKey: "Shows Settings panels for apps that ship a settings bundle but are normally hidden."),
        KeyCatalogEntry(key: "PSShouldIndexInternalSettings", domain: .preferences, group: "Settings", titleKey: "Index internal settings for search", detailKey: "Lets Spotlight index internal and hidden Settings pages so they appear in search."),
        KeyCatalogEntry(key: "UseDesktopNavigationBar", domain: .preferences, group: "Settings", titleKey: "Desktop-style navigation bar", detailKey: "Uses the wide desktop-style navigation bar layout in Settings. On by default on some layouts \u{2014} turn off to force the standard bar."),
        KeyCatalogEntry(key: "PSCoreSpolightIndexerAlwaysIndex", domain: .preferences, group: "Settings", titleKey: "Always re-index settings search", detailKey: "Forces the Settings Spotlight indexer to rebuild its index on every launch."),
        KeyCatalogEntry(key: "PSCoreSpolightIndexerNeverIndex", domain: .preferences, group: "Settings", titleKey: "Disable settings search indexing", detailKey: "Stops the Settings Spotlight indexer from running. Don't combine with the Always option."),
        KeyCatalogEntry(key: "kDontUseOldAction", domain: .preferences, group: "Settings", titleKey: "Skip legacy specifier actions", detailKey: "Advanced: makes Settings ignore legacy specifier actions. Some rows may stop responding \u{2014} leave off unless you need it."),
        KeyCatalogEntry(key: "ClassNameForListControllersAndCellsOverlayEnabled", domain: .preferences, group: "Settings", titleKey: "Show class-name overlay", detailKey: "Overlays the private class name on each Settings list and cell. Only visible on internal (debug) builds."),
        KeyCatalogEntry(key: "PSTableCellVisualLabelDebugging", domain: .preferences, group: "Settings", titleKey: "Highlight cell text labels", detailKey: "Tints Settings cell title and detail labels to debug their layout."),
        KeyCatalogEntry(key: "PSCoreSpolightIndexerWriteFedStatsStrings", domain: .preferences, group: "Settings", titleKey: "Write federated-stats strings", detailKey: "Developer flag that makes the Settings indexer emit federated-statistics strings."),
        KeyCatalogEntry(key: "AlwaysShowWeibo", domain: .preferences, group: "Settings", titleKey: "Always show Weibo settings", detailKey: "Forces the Weibo sharing settings to appear regardless of region."),
        KeyCatalogEntry(key: "PSSearchShowSectionInDetailText", domain: .preferences, group: "Settings", titleKey: "Section path in search results", detailKey: "Shows the section breadcrumb under each Settings search result. On by default \u{2014} turn off to hide it."),
        KeyCatalogEntry(key: "PSSearchIsEnabled", domain: .preferences, group: "Settings", titleKey: "Settings search", detailKey: "Search is on by default \u{2014} turn off to disable it. Only read on internal (debug) builds; no effect on release iOS."),
        KeyCatalogEntry(key: "PSSearchShowToggles", domain: .preferences, group: "Settings", titleKey: "Show toggles in search results", detailKey: "Shows inline switches in Settings search results. Only read on internal (debug) builds."),
        KeyCatalogEntry(key: "PSTestIsPearlInterlocked", domain: .preferences, group: "Settings", titleKey: "Force Face ID interlock (test)", detailKey: "Makes Settings treat Face ID as bio-locked out (affects the passcode/Face ID flow). Only read on internal (debug) builds \u{2014} no effect on release iOS.", internalOnly: true),
        // Phone
        KeyCatalogEntry(key: "suppressMultiwayRecentCalls", domain: .mobilePhone, group: "Phone", titleKey: "Hide conference calls in Recents", detailKey: "Leaves multiway (conference) calls out of the Recents list. Mainly affects the CarPlay Recents view."),
        KeyCatalogEntry(key: "StarkForceHardwareInterface", domain: .mobilePhone, group: "Phone", titleKey: "Force CarPlay hardware interface", detailKey: "CarPlay (Stark) debug flag that forces the hardware interface. No effect unless connected to CarPlay."),
        KeyCatalogEntry(key: "incomingCallRaiseToAnswerEnabledKey", domain: .coreTelephony, group: "Phone", titleKey: "Raise to answer", detailKey: "Answer an incoming call by raising the phone to your ear. Read by callservicesd from the telephony defaults \u{2014} domain may vary by build."),
        KeyCatalogEntry(key: "ForceDisableCallProximity", domain: .coreTelephony, group: "Phone", titleKey: "Disable call proximity sensor", detailKey: "Keeps the screen on during a call instead of blanking it near your face. Only read on internal (debug) builds \u{2014} no effect on release iOS.", internalOnly: true),
        // Dynamic Island
        KeyCatalogEntry(key: "SBAlwaysRenderSystemApertureFillOnGPU", domain: .globalPreferences, group: "Dynamic Island", titleKey: "Always render aperture fill on GPU", detailKey: "Forces the system aperture (Dynamic Island) fill to always render on the GPU."),
        KeyCatalogEntry(key: "SBNeverRenderSystemApertureFillOnGPU", domain: .globalPreferences, group: "Dynamic Island", titleKey: "Never render aperture fill on GPU", detailKey: "Forces the system aperture (Dynamic Island) fill to never render on the GPU."),
        KeyCatalogEntry(key: "SBAlwaysShowSystemApertureOnClonedDisplays", domain: .globalPreferences, group: "Dynamic Island", titleKey: "Show aperture on cloned displays", detailKey: "Keeps the system aperture (Dynamic Island) visible when the display is mirrored/cloned."),
        KeyCatalogEntry(key: "SBEnableSystemApertureStateCollection", domain: .globalPreferences, group: "Dynamic Island", titleKey: "Dynamic Island state logging", detailKey: "Diagnostics flag that adds the system aperture to state captures (sysdiagnose). On by default \u{2014} turn off to stop collecting it."),
        // Lock Screen
        KeyCatalogEntry(key: "SBMinimumLockscreenIdleTime", domain: .globalPreferences, group: "Lock Screen", titleKey: "Minimum Lock Screen idle time", detailKey: "Minimum time the Lock Screen stays idle before it dims/locks. Stored in seconds; set it in seconds below.", kind: .slider, slider: KeyCatalogSliderSpec(minValue: 0, maxValue: 300, defaultValue: 300, step: 5, unitKey: "sec", secondsMultiplier: 1)),
        // Gestures
        KeyCatalogEntry(key: "GesturesEnabled", domain: .globalPreferences, group: "Gestures", titleKey: "Enable gestures", detailKey: "Writes the GesturesEnabled preference."),
        KeyCatalogEntry(key: "EnableWakeGestureHaptic", domain: .coreMotion, group: "Gestures", titleKey: "Wake gesture haptic", detailKey: "Plays a haptic tap when the raise-to-wake gesture fires (CoreMotion)."),
        KeyCatalogEntry(key: "debugGestureEnabled", domain: .appStore, group: "Gestures", titleKey: "App Store debug gesture", detailKey: "Enables the hidden debug gesture in the App Store app."),
        // Diagnostics
        KeyCatalogEntry(key: "iMessageDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics", titleKey: "iMessage diagnostics", detailKey: "Enables the iMessage diagnostics logging preference."),
        KeyCatalogEntry(key: "IDSDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics", titleKey: "IDS diagnostics", detailKey: "Enables the Identity Services (IDS) diagnostics logging preference."),
        KeyCatalogEntry(key: "VCDiagnosticsEnabled", domain: .globalPreferences, group: "Diagnostics", titleKey: "VC diagnostics", detailKey: "Enables the FaceTime/VideoConference diagnostics logging preference."),
        // Writing Direction
        KeyCatalogEntry(key: "NSForceRightToLeftWritingDirection", domain: .globalPreferences, group: "Writing Direction", titleKey: "Force right-to-left layout", detailKey: "Forces the whole system UI into right-to-left writing direction, regardless of language. Refresh SpringBoard after applying."),
        KeyCatalogEntry(key: "NSForceLeftToRightWritingDirection", domain: .globalPreferences, group: "Writing Direction", titleKey: "Force left-to-right layout", detailKey: "Forces the whole system UI into left-to-right writing direction, regardless of language. Refresh SpringBoard after applying."),
        // Demo Mode
        KeyCatalogEntry(key: "SBStoreDemoAppLock", domain: .globalPreferences, group: "Demo Mode", titleKey: "Store demo app lock", detailKey: "Locks the device to the demo app. Combine with other demo flags for full store-demo behaviour."),
        KeyCatalogEntry(key: "SBAllowsTestingStoreDemoMode", domain: .globalPreferences, group: "Demo Mode", titleKey: "Allow testing store demo mode", detailKey: "Permits SpringBoard's store-demo code paths to run."),
        KeyCatalogEntry(key: "SBMenuBarDemoMode", domain: .globalPreferences, group: "Demo Mode", titleKey: "Menu bar demo mode", detailKey: "Enables a menu-bar demo mode (iPad). Numeric value.", kind: .slider, slider: KeyCatalogSliderSpec(minValue: 0, maxValue: 3, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        KeyCatalogEntry(key: "StoreDemoMode", domain: .demoSettings, group: "Demo Mode", titleKey: "Store demo mode", detailKey: "Turns Apple Store demo mode on. May lock the Home Screen and delete web clips on reboot."),
        KeyCatalogEntry(key: "LockIcons", domain: .demoSettings, group: "Demo Mode", titleKey: "Lock Home Screen icons", detailKey: "While demo mode is on, prevents rearranging or editing Home Screen icons."),
        KeyCatalogEntry(key: "FProgramNumber", domain: .demoSettings, group: "Demo Mode", titleKey: "Demo program number", detailKey: "Demo program ID (numeric).", kind: .slider, slider: KeyCatalogSliderSpec(minValue: 0, maxValue: 99, defaultValue: 0, step: 1, unitKey: "", secondsMultiplier: 1)),
        KeyCatalogEntry(key: "NanoPressDemoMode", domain: .demoSettings, group: "Demo Mode", titleKey: "Nano press demo mode", detailKey: "Apple Watch press/demo mode. iOS 27 only.", minOSMajor: 27),
        // Animations
        KeyCatalogEntry(key: "SBDisableSnapshots", domain: .globalPreferences, group: "Animations", titleKey: "Disable app snapshots", detailKey: "Stops SpringBoard from taking the App Switcher preview snapshots when you leave an app."),
        KeyCatalogEntry(key: "SBDisableIconFlyInAnimation", domain: .globalPreferences, group: "Animations", titleKey: "Disable icon fly-in animation", detailKey: "Skips the animation of Home Screen icons flying in after unlocking or closing an app."),
        // Experimental
        KeyCatalogEntry(key: "SBForceAllAppsToSupportLimitedResizing", domain: .globalPreferences, group: "Experimental", titleKey: "Force all apps to support limited resizing", detailKey: "Lets every app be resized into the new limited window sizes, even apps that do not opt in."),
        KeyCatalogEntry(key: "SBForceButterfly", domain: .globalPreferences, group: "Experimental", titleKey: "Force Butterfly", detailKey: "Forces the internal \u{201c}Butterfly\u{201d} layout mode on."),
        // Spotlight
        KeyCatalogEntry(key: "SBHomeScreenShowsSearchButton", domain: .globalPreferences, group: "Spotlight", titleKey: "Show Home Screen search button", detailKey: "Shows the Search button above the dock on the Home Screen."),
        // Gestures
        KeyCatalogEntry(key: "SBHorizontalReachabilityEnabledIfSupported", domain: .globalPreferences, group: "Gestures", titleKey: "Horizontal Reachability", detailKey: "Enables horizontal Reachability on devices that support it."),
        // Experimental
        KeyCatalogEntry(key: "SBRequireFreshTouch", domain: .globalPreferences, group: "Experimental", titleKey: "Require fresh touch", detailKey: "Requires a new, fresh touch before certain gestures are recognized."),
        // Developer
        KeyCatalogEntry(key: "SBShowHingeAngleHUD", domain: .globalPreferences, group: "Developer", titleKey: "Show hinge angle HUD", detailKey: "Shows a developer overlay with the device hinge angle (foldable hardware)."),
        // Experimental
        KeyCatalogEntry(key: "CornerPocket", domain: .globalPreferences, group: "Experimental", titleKey: "Corner Pocket", detailKey: "Writes the undocumented CornerPocket flag to SpringBoard as a dictionary ({ Enabled = true }). Experimental \u{2014} test whether it has any effect on your build. Refresh SpringBoard after applying.", onValue: ["Enabled": true]),
        KeyCatalogEntry(key: "SBSystemApertureEdgeInsets", domain: .globalPreferences, group: "Experimental", titleKey: "System aperture edge insets", detailKey: "Experimental \u{2014} the Dynamic Island's edge insets. iOS normally computes this at runtime, so a typed value may be ignored. Format: {top, left, bottom, right}. Leave empty to remove. Refresh SpringBoard after applying.", kind: .text),
        KeyCatalogEntry(key: "SBSystemApertureFrames", domain: .globalPreferences, group: "Experimental", titleKey: "System aperture frames", detailKey: "Experimental \u{2014} the Dynamic Island's frame. iOS normally derives this from the hardware cutout, so a typed value may be ignored. Format: {{x, y}, {w, h}}. Leave empty to remove. Refresh SpringBoard after applying.", kind: .text),
        // Developer
        KeyCatalogEntry(key: "BKDigitizerVisualizeTouches", domain: .backboardd, group: "Developer", titleKey: "Visualize touches", detailKey: "Shows on-screen touch points system-wide (backboardd)."),
        KeyCatalogEntry(key: "BKHideAppleLogoOnLaunch", domain: .backboardd, group: "Developer", titleKey: "Hide Apple logo on launch", detailKey: "Hides the Apple logo shown during boot/launch (backboardd)."),
        KeyCatalogEntry(key: "BKDigitizerVisualizeHitTestRegions", domain: .backboardd, group: "Developer", titleKey: "Visualize hit-test regions", detailKey: "Outlines touch hit-test regions on screen system-wide (backboardd)."),
        KeyCatalogEntry(key: "BKVisualizeMousePointer", domain: .backboardd, group: "Developer", titleKey: "Visualize mouse pointer", detailKey: "Shows a debug overlay for the mouse/trackpad pointer (backboardd)."),
        KeyCatalogEntry(key: "BKShowBuildNumber", domain: .backboardd, group: "Developer", titleKey: "Show build number", detailKey: "Shows the iOS build number overlaid on screen (backboardd)."),
        // Wi-Fi
        KeyCatalogEntry(key: "ShowWiFiAwareUI", domain: .wifiUI, group: "Wi-Fi", titleKey: "Show Wi-Fi Aware UI", detailKey: "Reveals the hidden Wi-Fi Aware interface in Settings."),
        KeyCatalogEntry(key: "ShowWiFiUI", domain: .wifiUI, group: "Wi-Fi", titleKey: "Show Wi-Fi UI", detailKey: "Reveals additional hidden Wi-Fi interface options in Settings.", onValue: "true"),
        // Spotlight
        KeyCatalogEntry(key: "SBSearchDisabledShortcuts", domain: .globalPreferences, group: "Spotlight", titleKey: "Disable Spotlight shortcuts", detailKey: "Turns off suggested app shortcuts in Spotlight search."),
        KeyCatalogEntry(key: "SBSearchDisabledDomains", domain: .globalPreferences, group: "Spotlight", titleKey: "Disable Spotlight search domains", detailKey: "Excludes certain result categories from Spotlight search."),
        // Developer
        KeyCatalogEntry(key: "SBDisableAutomaticMallocStackLogging", domain: .globalPreferences, group: "Developer", titleKey: "Disable malloc stack logging", detailKey: "Stops SpringBoard from auto-recording memory allocation stacks (a debugging aid)."),
        KeyCatalogEntry(key: "SBEnableDynamicJetsamLimits", domain: .globalPreferences, group: "Developer", titleKey: "Dynamic Jetsam memory limits", detailKey: "Lets SpringBoard vary per-app memory (Jetsam) limits dynamically."),
        // Alerts
        KeyCatalogEntry(key: "SBSupressAlertsForKeynote", domain: .globalPreferences, group: "Alerts", titleKey: "Suppress alerts during Keynote", detailKey: "Hides system alerts while a Keynote presentation is running."),
        KeyCatalogEntry(key: "SBSuppressNoSimAlert", domain: .globalPreferences, group: "Alerts", titleKey: "Suppress \u{201c}No SIM\u{201d} alert", detailKey: "Stops the \u{201c}No SIM Card Installed\u{201d} alert from appearing."),
        // Hardware Buttons
        KeyCatalogEntry(key: "SBHardwareButtonHintDropletsEnabled", domain: .globalPreferences, group: "Hardware Buttons", titleKey: "Hardware button hint droplets", detailKey: "Shows the hint droplets near the hardware buttons (e.g. Action button / Camera Control)."),
        KeyCatalogEntry(key: "SBHardwareButtonHintDropletsAlwaysVisibleInSnapshots", domain: .globalPreferences, group: "Hardware Buttons", titleKey: "Keep button hints in screenshots", detailKey: "Keeps the hardware-button hint droplets visible in snapshots and screenshots."),
        // Notifications
        KeyCatalogEntry(key: "SBAllowNotificationsDuringScreenSharing", domain: .globalPreferences, group: "Notifications", titleKey: "Allow notifications while screen sharing", detailKey: "Shows notification banners even while the screen is being shared or recorded."),
        // Developer
        KeyCatalogEntry(key: "showInternalWidgets", domain: .chronod, group: "Developer", titleKey: "Show internal widgets", detailKey: "Enables internal and debug widgets in the widget gallery."),
        KeyCatalogEntry(key: "SBOnenessUnlockPrototyping", domain: .globalPreferences, group: "Developer", titleKey: "Oneness unlock prototyping", detailKey: "Internal unlock-flow prototyping flag from SpringBoardFoundation; effect is gated to internal builds.", internalOnly: true),
        // Hardware Buttons
        KeyCatalogEntry(key: "SBDisableHomeButton", domain: .globalPreferences, group: "Hardware Buttons", titleKey: "Disable Home button", detailKey: "Disables the Home button. Use with caution on devices that rely on it."),
        KeyCatalogEntry(key: "SBDisableHomeButtonDoublePress", domain: .globalPreferences, group: "Hardware Buttons", titleKey: "Disable Home double-press", detailKey: "Turns off the double-press Home button shortcut."),
        // Gestures
        KeyCatalogEntry(key: "SBUseSystemGestures", domain: .globalPreferences, group: "Gestures", titleKey: "Enable system gestures", detailKey: "Enables the system edge and multitasking gestures."),
        // Lock Screen
        KeyCatalogEntry(key: "SBHideNotifications", domain: .globalPreferences, group: "Lock Screen", titleKey: "Hide Lock Screen notifications", detailKey: "Hides notifications on the Lock Screen."),
        KeyCatalogEntry(key: "SBShowLegalTextOnLockScreen", domain: .globalPreferences, group: "Lock Screen", titleKey: "Show legal text on Lock Screen", detailKey: "Shows regulatory/legal text on the Lock Screen."),
        // Notifications
        KeyCatalogEntry(key: "SBBatteryWidgetAlwaysAvailable", domain: .globalPreferences, group: "Notifications", titleKey: "Battery widget always available", detailKey: "Keeps the battery widget available regardless of device support."),
        KeyCatalogEntry(key: "SBNotificationCenterUseDuet", domain: .globalPreferences, group: "Notifications", titleKey: "Use Duet in Notification Center", detailKey: "Uses the Duet suggestion engine inside Notification Center."),
        // Developer
        KeyCatalogEntry(key: "SBShowInternalApps", domain: .globalPreferences, group: "Developer", titleKey: "Show internal apps", detailKey: "Reveals internal/hidden Apple system apps on the Home Screen."),
        // Experimental
        KeyCatalogEntry(key: "SBPlaySoundOnDeviceWake", domain: .globalPreferences, group: "Experimental", titleKey: "Play sound on wake", detailKey: "Plays a sound each time the device wakes."),
        // Photos
        KeyCatalogEntry(key: "PhotosDiagnosticsDisabled", domain: .preferences, group: "Photos", titleKey: "Disable Photos diagnostics", detailKey: "Turns off the Photos diagnostics logging switch."),
        KeyCatalogEntry(key: "OverrideLocationAppOrGeneral", domain: .preferences, group: "Photos", titleKey: "Location override", detailKey: "Overrides whether Photos location uses the app or the General setting.", kind: .text),
        KeyCatalogEntry(key: "IncludeScreenshots", domain: .mobileSlideshow, group: "Photos", titleKey: "Include Screenshots", detailKey: "Includes screenshots in the main Photos library."),
        KeyCatalogEntry(key: "IncludeSharedWithYou", domain: .mobileSlideshow, group: "Photos", titleKey: "Include Shared with You", detailKey: "Includes Shared with You items in the library."),
        KeyCatalogEntry(key: "IncludeFromMyMac", domain: .mobileSlideshow, group: "Photos", titleKey: "Include from My Mac", detailKey: "Includes items synced from your Mac."),
        KeyCatalogEntry(key: "sharedAlbumShowCommentBadges", domain: .mobileSlideshow, group: "Photos", titleKey: "Shared album comment badges", detailKey: "Shows comment badges on shared albums."),
        KeyCatalogEntry(key: "PXInternalUIDisabled", domain: .mobileSlideshow, group: "Photos", titleKey: "Disable internal Photos UI", detailKey: "Hides the Photos internal (debug) UI."),
        KeyCatalogEntry(key: "allPhotosAspectFit", domain: .mobileSlideshow, group: "Photos", titleKey: "All Photos aspect fit", detailKey: "Fits items to aspect ratio in the All Photos grid."),
        KeyCatalogEntry(key: "allPhotosAspectFitInCompact", domain: .mobileSlideshow, group: "Photos", titleKey: "All Photos aspect fit (compact)", detailKey: "Aspect-fits the All Photos grid in compact width."),
        KeyCatalogEntry(key: "photosGridAspectFit", domain: .mobileSlideshow, group: "Photos", titleKey: "Photos grid aspect fit", detailKey: "Fits items to aspect ratio in the photos grid."),
        KeyCatalogEntry(key: "photosGridAspectFitInCompact", domain: .mobileSlideshow, group: "Photos", titleKey: "Photos grid aspect fit (compact)", detailKey: "Aspect-fits the photos grid in compact width."),
        KeyCatalogEntry(key: "didShowCurationFooter", domain: .mobileSlideshow, group: "Photos", titleKey: "Curation footer shown", detailKey: "Marks the curation footer as already shown."),
        KeyCatalogEntry(key: "didShowCompletedCurationFooterAnimation", domain: .mobileSlideshow, group: "Photos", titleKey: "Curation footer animation shown", detailKey: "Marks the completed-curation footer animation as shown."),
        KeyCatalogEntry(key: "curatedLibraryZoomLevel", domain: .mobileSlideshow, group: "Photos", titleKey: "Curated library zoom level", detailKey: "Zoom level for the curated library view.", kind: .integer),
        KeyCatalogEntry(key: "allPhotosColumns", domain: .mobileSlideshow, group: "Photos", titleKey: "All Photos columns", detailKey: "Number of columns in the All Photos grid.", kind: .integer),
        KeyCatalogEntry(key: "allPhotosLibraryPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos", titleKey: "Library item columns", detailKey: "Preferred individual-item columns in the library.", kind: .integer),
        KeyCatalogEntry(key: "photosGridColumns", domain: .mobileSlideshow, group: "Photos", titleKey: "Photos grid columns", detailKey: "Number of columns in the photos grid.", kind: .integer),
        KeyCatalogEntry(key: "photosGridPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos", titleKey: "Grid item columns", detailKey: "Preferred individual-item columns in the grid.", kind: .integer),
        KeyCatalogEntry(key: "searchPreferredIndividualItemsColumns", domain: .mobileSlideshow, group: "Photos", titleKey: "Search item columns", detailKey: "Preferred individual-item columns in search.", kind: .integer),
        KeyCatalogEntry(key: "lastRadarPromptAnsweredQuestionCount", domain: .mobileSlideshow, group: "Photos", titleKey: "Radar prompt answered count", detailKey: "Number of answered questions in the last feedback prompt.", kind: .integer),
        KeyCatalogEntry(key: "infoPanelLastSnappedWidgetIdentifier", domain: .mobileSlideshow, group: "Photos", titleKey: "Info panel last widget", detailKey: "Identifier of the last snapped info-panel widget.", kind: .text),
        // Phone
        KeyCatalogEntry(key: "PhoneLayout", domain: .mobilePhone, group: "Phone", titleKey: "Phone layout", detailKey: "Layout mode for the Phone app.", kind: .integer),
        KeyCatalogEntry(key: "TapRecentsToCall", domain: .mobilePhone, group: "Phone", titleKey: "Tap Recents to call", detailKey: "Tapping a recent entry places the call directly."),
        KeyCatalogEntry(key: "wantsDataLoadingWithNoUI", domain: .mobilePhone, group: "Phone", titleKey: "Load data without UI", detailKey: "Loads Phone data without showing its UI."),
        KeyCatalogEntry(key: "PhoneAppSafeModeEnabled", domain: .mobilePhone, group: "Phone", titleKey: "Phone safe mode", detailKey: "Runs the Phone app in safe mode."),
        KeyCatalogEntry(key: "WantsDebugForceRecentsCrash", domain: .mobilePhone, group: "Phone", titleKey: "Force Recents crash (debug)", detailKey: "Debug: forces a crash in Recents. Internal use."),
        KeyCatalogEntry(key: "DidFinishLoadingContent", domain: .mobilePhone, group: "Phone", titleKey: "Finished loading content", detailKey: "Marks Phone content as finished loading."),
        KeyCatalogEntry(key: "WantsKeypadDebug", domain: .mobilePhone, group: "Phone", titleKey: "Keypad debug", detailKey: "Debug: shows keypad debug labels. Internal use."),
        KeyCatalogEntry(key: "WifiCallingCallFailureAlertShowCount", domain: .mobilePhone, group: "Phone", titleKey: "Wi-Fi calling alert count", detailKey: "How many times the Wi-Fi calling failure alert has shown.", kind: .integer),
        KeyCatalogEntry(key: "filterUnknownCallersAsNewCallers", domain: .telephonyUtilities, group: "Phone", titleKey: "Filter unknown callers as new", detailKey: "Treats unknown callers as new callers when filtering."),
        KeyCatalogEntry(key: "DebugAllowedHandle", domain: .telephonyUtilities, group: "Phone", titleKey: "Debug allowed handle", detailKey: "Debug: an allowed call handle. Internal use.", kind: .text),
        KeyCatalogEntry(key: "maxJunkLevel", domain: .telephonyUtilities, group: "Phone", titleKey: "Max junk level", detailKey: "Junk-call filtering threshold.", kind: .integer),
        KeyCatalogEntry(key: "BusinessConnectCallingDisabled", domain: .telephonyUtilities, group: "Phone", titleKey: "Disable Business Connect calling", detailKey: "Disables Business Connect calling (1 to disable).", kind: .integer),
        KeyCatalogEntry(key: "showSubscriptionList", domain: .telephonyPreferences, group: "Phone", titleKey: "Show subscription list", detailKey: "Shows the carrier subscription list."),
        KeyCatalogEntry(key: "ContinuityCaptureDisabled", domain: .cameraCapture, group: "Phone", titleKey: "Disable Continuity Capture", detailKey: "Disables Continuity Capture during calls."),
        KeyCatalogEntry(key: "SBSensitiveUIEnabled", domain: .globalPreferences, group: "Phone", titleKey: "Sensitive UI during calls", detailKey: "Allows sensitive UI during calls instead of hiding it."),
        // Call History
        KeyCatalogEntry(key: "cloudKitEnabled", domain: .callHistory, group: "Call History", titleKey: "Call history iCloud sync", detailKey: "Enables iCloud sync for call history."),
        KeyCatalogEntry(key: "keepCallsTimeIntervalType", domain: .callHistory, group: "Call History", titleKey: "Keep calls interval", detailKey: "How long call history is kept (interval type).", kind: .integer),
        // Settings
        KeyCatalogEntry(key: "enableTTR", domain: .preferences, group: "Settings", titleKey: "Enable Tap to Radar", detailKey: "Enables the Tap-to-Radar diagnostics shortcut."),
        KeyCatalogEntry(key: "PSCoreSpolightSkipInternalManifests", domain: .preferences, group: "Settings", titleKey: "Skip internal Spotlight manifests", detailKey: "Skips internal manifests during Settings Spotlight indexing."),
    ]
}

