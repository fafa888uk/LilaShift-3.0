// SPDX-License-Identifier: GPL-3.0-only
//
//  SpringBoard.swift
//  Catalog of SpringBoard / global-domain preference switches and the model
//  that reads, toggles and applies them.
//
//  Key names and target domains are taken from leminlimez/Nugget's tweak_loader
//  (AGPL-3.0). Nugget delivers them through the Managed Preferences domain via a
//  backup restore; Facet writes the matching user-domain preference file through
//  hotd0g instead. These are private keys: a project using one does not mean it
//  is honored on every iOS version or device.
//

import Combine
import Foundation
import SwiftUI

/// One boolean preference switch. "On" means the key is present and true; "off"
/// means the key is removed.
struct SBTweak: Identifiable {
    let key: String
    let domain: PlistDomain
    let group: String
    let titleKey: String
    let detailKey: String
    /// Bound with BSDefaultDomainOptionInternalOnly (0x4) in iOS 27 SpringBoardFoundation;
    /// ignored on customer builds unless internal UI is enabled.
    var internalOnly: Bool = false
    /// Optional non-boolean value to write when toggled on (nil writes `true`).
    var onValue: Any? = nil
    /// Companion boolean keys in the same domain toggled alongside `key`.
    var companionKeys: [String] = []
    /// The key actually written when it differs from `key`. `key` stays
    /// the unique catalog/state identity, so two tweaks may write the
    /// same preference key into different domains (line F1 status-bar
    /// catalog: the UIKit-domain build-version entry).
    var prefKey: String? = nil
    /// Additional domains that receive the same `key` / `onValue`
    /// alongside `domain` (line F1, mirroring the mechanism the
    /// catalog's source project uses for SpringBoard-global pairs).
    var companionDomains: [PlistDomain] = []

    var effectiveKey: String { prefKey ?? key }
    /// Minimum iOS major version required to show this tweak.
    var minOSMajor: Int? = nil
    /// Hide on newer iPhone hardware majors that already ship this feature natively
    /// (e.g. `16` shows on iPhone16,* and older, hides on iPhone17,* / 16 series and newer).
    var maxIPhoneMajor: Int? = nil

    var id: String { key }
}

private enum DeviceFilter {
    static let osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    /// Parses `iPhone18,2` -> `18`; returns `nil` on non-iPhone devices.
    static let iPhoneMajor: Int? = {
        var sys = utsname()
        uname(&sys)
        let id = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        guard id.hasPrefix("iPhone") else { return nil }
        let rest = id.dropFirst("iPhone".count)
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }()

    static func matches(_ tweak: SBTweak) -> Bool {
        if let minOS = tweak.minOSMajor, osMajor < minOS { return false }
        if let maxHW = tweak.maxIPhoneMajor, let hw = iPhoneMajor, hw > maxHW { return false }
        return true
    }
}

enum SBCatalog {
    static let groups: [String] = [
        "Dynamic Island", "Lock Screen", "Power", "Date & Time", "Status Bar",
        "Notifications", "Home Screen",
        "Display", "Safari", "Clipboard", "Accessibility",
        "Camera", "Camera Features",
        "Developer", "Liquid Glass",
    ]

    static let tweaks: [SBTweak] = [
        // Dynamic Island
        SBTweak(key: "SBAlwaysShowSystemApertureInSnapshots", domain: .springboard, group: "Dynamic Island",
                titleKey: "Show Dynamic Island in screenshots",
                detailKey: "On a device with a Dynamic Island, screenshots keep showing it even with no Live Activity.",
                internalOnly: true),
        SBTweak(key: "SBSuppressDynamicIslandCompletely", domain: .springboard, group: "Dynamic Island",
                titleKey: "Hide the Dynamic Island UI",
                detailKey: "Suppresses the software Dynamic Island while using the device. The physical cutout stays.",
                internalOnly: true),
        // Lock Screen
        SBTweak(key: "SBShowAuthenticationEngineeringUI", domain: .springboard, group: "Lock Screen",
                titleKey: "Show authentication debug lines",
                detailKey: "Draws the red/green engineering indicators during Lock Screen authentication.",
                internalOnly: true),
        SBTweak(key: "SBNeverBreadcrumb", domain: .springboard, group: "Lock Screen",
                titleKey: "Hide the back-to-app breadcrumb",
                detailKey: "Removes the top-left “back to …” chip after following a link into another app."),
        SBTweak(key: "SBShowSupervisionTextOnLockScreen", domain: .springboard, group: "Lock Screen",
                titleKey: "Show supervision text on Lock Screen",
                detailKey: "Shows the device-supervision line on the Lock Screen."),
        SBTweak(key: "SBDontLockAfterCrash", domain: .springboard, group: "Lock Screen",
                titleKey: "Don’t lock after a crash",
                detailKey: "Keeps the device unlocked after a SpringBoard crash instead of returning to the Lock Screen."),
        // Power
        SBTweak(key: "SBHideACPower", domain: .springboard, group: "Power",
                titleKey: "Hide the charging banner",
                detailKey: "Hides the on-screen charging notice. Charging itself is unchanged."),
        SBTweak(key: "SBDontDimOrLockOnAC", domain: .springboard, group: "Power",
                titleKey: "Stay awake while charging",
                detailKey: "Keeps the screen from auto-dimming and locking while connected to power."),
        SBTweak(key: "SBHideLowPowerAlerts", domain: .springboard, group: "Power",
                titleKey: "Hide low power alerts",
                detailKey: "Hides the low-battery prompts. It does not turn on Low Power Mode."),
        // Date & Time
        SBTweak(key: "AppleICUTimeFormatStrings", domain: .globalPreferences, group: "Date & Time",
                titleKey: "Show seconds in system time (HH:mm:ss)",
                detailKey: "Sets AppleICUTimeFormatStrings so system time displays seconds. Force-restart after applying.",
                onValue: ["1": "HH:mm:ss", "2": "HH:mm:ss"]),
        // Status Bar
        SBTweak(key: "UIStatusBarShowBuildVersion", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show build number in the status bar",
                detailKey: "Replaces the status-bar clock area with the system build number."),
        // Line L (L-20): show hidden icons — the same
        // SBIconVisibility global-preference write the
        // customization toolboxes ship, on PlistStore's
        // existing backup/read-back path.
        SBTweak(key: "SBIconVisibility", domain: .globalPreferences, group: "Display",
                titleKey: "Show hidden icons on the Home Screen",
                detailKey: "Writes SBIconVisibility so SpringBoard lists icons it normally hides. May need a SpringBoard database rebuild and reboot to take effect."),
        SBTweak(key: "SBDisableClockIconSecondsHand", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Freeze the Clock icon second hand",
                detailKey: "Stops the live second hand on the Clock app icon."),
        // Line F1 (Facet v0.2.6 catalog completion): the eleven
        // tweaks the local catalog was missing. Paired keys write the
        // global domain and mirror into the springboard domain where
        // that domain is writable. SBDisableIconFlyInAnimation also
        // covers the Erosion GlobalPrefs fly-in item (2-26) and
        // SBSuppressAppShortcutTruncation the Samae S-13 companion
        // item — one catalog entry each, not two.
        SBTweak(key: "SBStatusBarSingleTapOpensControlCenter", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Single-tap status bar opens Control Center",
                detailKey: "Opens Control Center with a single tap on the status bar instead of swiping down.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBShowRSSI", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show numeric signal RSSI (dBm)",
                detailKey: "Displays numeric cellular RSSI signal strength in the status bar.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBSuppressNoSimAlert", domain: .globalPreferences, group: "Notifications",
                titleKey: "Suppress “No SIM Card Installed” alert",
                detailKey: "Permanently hides the “No SIM Card Installed” popup on SIM-free devices.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBAllowNotificationsDuringScreenSharing", domain: .globalPreferences, group: "Notifications",
                titleKey: "Allow notifications while screen sharing",
                detailKey: "Continues showing notification banners during screen recording or AirPlay mirroring.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBForceAllAppsToSupportLimitedResizing", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Force all apps to support window resizing",
                detailKey: "Allows every app to be resized in windowed / foldable multitasking, even apps that do not opt in.",
                companionDomains: [.springboard],
                minOSMajor: 26),
        SBTweak(key: "SBDisableIconFlyInAnimation", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Skip unlock icon fly-in animation",
                detailKey: "Skips the Home Screen icon fly-in transition when unlocking or closing apps.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBDisableSnapshots", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable App Switcher snapshots",
                detailKey: "Stops SpringBoard from capturing app preview snapshots when leaving an app.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBDisableParallax", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable wallpaper & icon parallax",
                detailKey: "Turns off the tilt parallax motion effect on Home Screen icons and wallpaper.",
                companionDomains: [.springboard]),
        SBTweak(key: "SBSuppressAppShortcutTruncation", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Don’t truncate Quick Action titles",
                detailKey: "Shows full multi-word action titles when long-pressing Home Screen app icons.",
                companionDomains: [.springboard]),
        SBTweak(key: "EnableWakeGestureHaptic", domain: .coreMotion, group: "Home Screen",
                titleKey: "Haptic tap on Raise to Wake",
                detailKey: "Plays a subtle haptic tap whenever Raise to Wake turns on the screen."),
        // Line F1 (S-13 SpringBoard formal catalog): the remaining
        // keys from the formal batch, in the global domain as in the
        // source catalog. The two numeric slider keys of that batch
        // (SBMainDisplayDarkeningPercentage,
        // SBScreenLongevityDimInterval) are intentionally not in
        // this boolean catalog — see the line-F1 report.
        SBTweak(key: "SBHomeLargeIcons", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Large app icons",
                detailKey: "Uses the larger default icon size on the Home Screen."),
        SBTweak(key: "SBDisableLiveIcons", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Disable live icons",
                detailKey: "Stops live icon updates (such as Clock and Calendar) on the Home Screen."),
        SBTweak(key: "SBEnableHomeScreenWallpaperDimming", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Dim Home Screen wallpaper",
                detailKey: "Darkens the wallpaper behind the Home Screen icons."),
        SBTweak(key: "SBAppLibraryInDockEnabled", domain: .globalPreferences, group: "Home Screen",
                titleKey: "App Library in dock (iPad)",
                detailKey: "Shows the App Library button in the iPad dock."),
        SBTweak(key: "SBHomeSidebarIsPinned", domain: .globalPreferences, group: "Home Screen",
                titleKey: "Pin Home Screen sidebar (iPad)",
                detailKey: "Keeps the iPad Home Screen sidebar pinned open."),
        SBTweak(key: "SBDisableIdleSleep", domain: .globalPreferences, group: "Power",
                titleKey: "Never sleep",
                detailKey: "Stops the screen from auto-locking or sleeping on idle. Can increase battery drain and burn-in risk."),
        SBTweak(key: "SBAllowScreenLongevityAutoDim", domain: .globalPreferences, group: "Power",
                titleKey: "Screen longevity auto-dim",
                detailKey: "Allows the display to auto-dim for screen longevity after the dim interval."),
        SBTweak(key: "SBDisableAutoDim", domain: .globalPreferences, group: "Power",
                titleKey: "Disable auto-dim",
                detailKey: "Stops the screen from automatically dimming before it locks."),
        SBTweak(key: "SBLowBatteryLevel", domain: .globalPreferences, group: "Power",
                titleKey: "Low battery warning level",
                detailKey: "Sets the battery percentage at which the low-battery alert appears to 20%.",
                onValue: 20),
        // Display (verified non-internal QuartzCore preference)
        SBTweak(key: "CAEnableExternalHighRefreshRateAndVRR", domain: .coreAnimation, group: "Display",
                titleKey: "External display high refresh rate & VRR",
                detailKey: "Unlocks high refresh rate and Variable Refresh Rate (VRR) on external USB-C displays."),
        // Safari (verified non-internal MobileSafari / SafariShared preferences)
        SBTweak(key: "DebugUnlimitedTabsEnabled", domain: .safari, group: "Safari",
                titleKey: "Unlimited Safari tabs",
                detailKey: "Removes Safari’s 500-tab limit."),
        SBTweak(key: "WBSAutoDarkModeEnabled", domain: .safari, group: "Safari",
                titleKey: "Safari automatic dark mode for web pages",
                detailKey: "Enables Safari’s built-in automatic dark appearance for light websites (iOS 27+).",
                minOSMajor: 27),
        // Clipboard (verified non-internal pasted preferences)
        SBTweak(key: "UseContinuity", domain: .pasteboard, group: "Clipboard",
                titleKey: "Disable Universal Clipboard only",
                detailKey: "Stops cross-device clipboard sync while keeping Handoff enabled.",
                onValue: false),
        SBTweak(key: "AnnounceAllPastes", domain: .pasteboard, group: "Clipboard",
                titleKey: "Announce all silent pastes",
                detailKey: "Forces the top paste banner even for silently allowed background reads."),
        SBTweak(key: "PlaySoundOnPaste", domain: .pasteboard, group: "Clipboard",
                titleKey: "Play sound on paste",
                detailKey: "Plays a system alert sound whenever an app reads or pastes from the clipboard."),
        // Accessibility & Haptics (verified non-internal AccessibilityUtilities preferences)
        SBTweak(key: "AXSBackTapConfirmationBannerEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "Hide Back Tap confirmation banner",
                detailKey: "Suppresses the top notification banner when triggering Back Tap.",
                onValue: false),
        SBTweak(key: "AXSHapticMusicEnhancedPercussion", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced percussion",
                detailKey: "Boosts drum and percussion tactile feedback in Music Haptics."),
        SBTweak(key: "AXSHapticMusicEnhancedVocals", domain: .accessibility, group: "Accessibility",
                titleKey: "Music Haptics enhanced vocals",
                detailKey: "Boosts vocal tactile feedback in Music Haptics."),
        SBTweak(key: "AXSAssistiveTouchBubbleModeEnabled", domain: .accessibility, group: "Accessibility",
                titleKey: "AssistiveTouch bubble mode",
                detailKey: "Enables the floating bubble interaction style for AssistiveTouch."),
        // Camera (verified retail-off preferences in com.apple.camera.plist)
        SBTweak(key: "CAMUserPreferenceEnableHistogram", domain: .camera, group: "Camera",
                titleKey: "Live histogram",
                detailKey: "Shows a real-time luminance/color histogram in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentEnableHistogram"]),
        SBTweak(key: "CAMUserPreferenceEnableZoomPIP", domain: .camera, group: "Camera",
                titleKey: "Telephoto zoom PIP",
                detailKey: "Shows a corner framing preview window when zoomed in."),
        SBTweak(key: "CAMUserPreferenceEnableCaptureIndicators", domain: .camera, group: "Camera",
                titleKey: "Viewfinder pro indicators",
                detailKey: "Enables top-bar capture indicators in the Camera viewfinder.",
                companionKeys: ["CAMFeatureDevelopmentCaptureIndicatorsSupported"]),
        SBTweak(key: "CAMUserPreferenceAlwaysShowExposureDurationIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show shutter speed",
                detailKey: "Keeps the live exposure duration visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowWhiteBalanceIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show white balance",
                detailKey: "Keeps the live white balance visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowLensApertureIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show lens aperture",
                detailKey: "Keeps the live physical aperture readout visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowLensPositionIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show focus distance",
                detailKey: "Keeps the live manual focus position indicator visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceAlwaysShowFrontPIPIndicator", domain: .camera, group: "Camera",
                titleKey: "Always show Dual Capture PIP indicator",
                detailKey: "Keeps the front camera PIP status indicator visible in the viewfinder."),
        SBTweak(key: "CAMUserPreferenceDisableBurstFromTimer", domain: .camera, group: "Camera",
                titleKey: "Single shot on timer (no 10-burst)",
                detailKey: "Takes a single photo instead of a 10-photo burst when using the self-timer."),
        SBTweak(key: "CAMUserPreferencePreserveAllSettings", domain: .camera, group: "Camera",
                titleKey: "Preserve all Camera settings",
                detailKey: "Remembers all Camera modes, controls, and parameters across launches."),
        SBTweak(key: "CAMUserPreferenceStarburstMitigation", domain: .camera, group: "Camera",
                titleKey: "Night starburst mitigation",
                detailKey: "Reduces bright point-light starburst glare in night photos."),
        SBTweak(key: "CAMUserPreferenceProvenanceCaptureEnabled", domain: .camera, group: "Camera",
                titleKey: "C2PA provenance capture",
                detailKey: "Embeds tamper-evident C2PA authenticity metadata into captured photos."),
        SBTweak(key: "CAMUserPreferenceSolCamShowOrientationOverlay", domain: .camera, group: "Camera",
                titleKey: "Orientation guide overlay",
                detailKey: "Shows the Camera orientation overlay guide."),
        // Line F1 (S-15 camera batch, T-13 companion alignment):
        // device-gated Camera user preferences. Each is honored only
        // where the device/build supports the capability; writing it
        // requests the feature and is a no-op elsewhere. All go
        // through the same camera-domain PlistStore path as the
        // existing camera switches (per-key snapshot, read-back,
        // restore).
        SBTweak(key: "CAMUserPreferenceEnableProResControl", domain: .camera, group: "Camera",
                titleKey: "ProRes video control",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableLinearDNGControl", domain: .camera, group: "Camera",
                titleKey: "RAW (Linear DNG) control",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnablePhotoFormatControl", domain: .camera, group: "Camera",
                titleKey: "Photo format control (RAW/HEIF)",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnablePALVideoFormats", domain: .camera, group: "Camera",
                titleKey: "PAL video formats",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableResponsiveShutter", domain: .camera, group: "Camera",
                titleKey: "Responsive (zero-lag) shutter",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnhancedVideoStabilization", domain: .camera, group: "Camera",
                titleKey: "Enhanced video stabilization",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceActionModeLowLightEnabled", domain: .camera, group: "Camera",
                titleKey: "Action mode low-light",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceAutoLowLightVideoEnabled", domain: .camera, group: "Camera",
                titleKey: "Auto low-light video",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceMixAudioWithOthers", domain: .camera, group: "Camera",
                titleKey: "Mix audio with other apps",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceAudioWindRemoval", domain: .camera, group: "Camera",
                titleKey: "Audio wind removal",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceLockWhiteBalanceDuringVideoRecording", domain: .camera, group: "Camera",
                titleKey: "Lock white balance in video",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceContentAwareDistortionCorrection", domain: .camera, group: "Camera",
                titleKey: "Content-aware distortion correction",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceMirrorFrontCameraCaptures", domain: .camera, group: "Camera",
                titleKey: "Mirror front camera",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableSemanticDevelopment", domain: .camera, group: "Camera",
                titleKey: "Semantic development (RAW styling)",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableDepthSuggestion", domain: .camera, group: "Camera",
                titleKey: "Depth suggestion in Photo mode",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceHDR10BitVideoEnabled", domain: .camera, group: "Camera",
                titleKey: "HDR 10-bit video",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableSuperWideAutoMacro", domain: .camera, group: "Camera",
                titleKey: "Super-wide auto macro",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceShowImageAnalysis", domain: .camera, group: "Camera",
                titleKey: "Live Text / image analysis in viewfinder",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceModernHDRBehavior", domain: .camera, group: "Camera",
                titleKey: "Modern HDR behavior",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceModernHDRKeepNormalPhoto", domain: .camera, group: "Camera",
                titleKey: "HDR keep normal photo",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferencesWantsSmartFramingAutoZoomDefault", domain: .camera, group: "Camera",
                titleKey: "Smart framing auto-zoom",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferencesWantsSmartFramingAutoRotationDefault", domain: .camera, group: "Camera",
                titleKey: "Smart framing auto-rotation",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it."),
        SBTweak(key: "CAMUserPreferenceEnableLockAsShutter", domain: .camera, group: "Camera",
                titleKey: "Lock button as shutter",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it.", internalOnly: true),
        SBTweak(key: "CAMUserPreferenceDebugTransientAssets", domain: .camera, group: "Camera",
                titleKey: "Debug transient assets",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it.", internalOnly: true),
        SBTweak(key: "CAMUserPreferenceDebugBurstRespectsEncodingSettings", domain: .camera, group: "Camera",
                titleKey: "Debug burst respects encoding",
                detailKey: "Device-gated Camera feature. Forces this Camera feature on where supported; no effect on devices without it.", internalOnly: true),
        SBTweak(key: "CAMFeatureDevelopmentDisableAudio", domain: .camera, group: "Camera",
                titleKey: "Mute video recording audio",
                detailKey: "Disables audio capture when recording video in Camera."),
        SBTweak(key: "CAMFeatureDevelopmentUsePhoneAltLayout", domain: .camera, group: "Camera",
                titleKey: "Alternate Camera UI layout",
                detailKey: "Uses the alternate iPhone layout in Camera."),
        SBTweak(key: "CAMFeatureDevelopmentFrontRearSimultaneousVideo", domain: .camera, group: "Camera",
                titleKey: "Dual front & rear video",
                detailKey: "Enables simultaneous front and rear video recording in Camera.",
                companionKeys: [
                    "CAMUserPreferenceEnableFrontRearSimultaneousVideo",
                    "CAMUserPreferencePreserveFrontRearSimultaneousVideoEnabled",
                ]),

        // Camera Features (auto-hidden on devices/OS versions that already ship or lack them)
        SBTweak(key: "CAMFeatureDevelopmentAllowSuperWideTeleNightMode", domain: .camera, group: "Camera Features",
                titleKey: "Ultra Wide & Telephoto Night mode",
                detailKey: "Enables Night mode on Ultra Wide and Telephoto lenses on older models.",
                maxIPhoneMajor: 12),
        SBTweak(key: "CAMFeatureDevelopmentAllowCinematicAudio", domain: .camera, group: "Camera Features",
                titleKey: "Cinematic audio mixing",
                detailKey: "Enables Cinematic audio capture capability on older models.",
                maxIPhoneMajor: 16),
        SBTweak(key: "CAMFeatureDevelopmentAllowTrueVideo", domain: .camera, group: "Camera Features",
                titleKey: "TrueVideo",
                detailKey: "Enables TrueVideo capture capability on older models.",
                maxIPhoneMajor: 16),
        SBTweak(key: "CAMFeatureDevelopmentAllowSmartFraming", domain: .camera, group: "Camera Features",
                titleKey: "Smart Framing",
                detailKey: "Enables Center Stage / Smart Framing capability on older models.",
                minOSMajor: 26,
                maxIPhoneMajor: 17),
        SBTweak(key: "CAMFeatureDevelopmentAllowAutoSmartFraming", domain: .camera, group: "Camera Features",
                titleKey: "Auto Smart Framing",
                detailKey: "Enables automatic Smart Framing adjustment on older models.",
                minOSMajor: 26,
                maxIPhoneMajor: 17),
        SBTweak(key: "CAMFeatureDevelopmentPersonalPhotographerSupported", domain: .camera, group: "Camera Features",
                titleKey: "Personal Photographer mode",
                detailKey: "Enables the iOS 27 Personal Photographer guided capture mode.",
                onValue: 1,
                companionKeys: [
                    "CAMFeatureDevelopmentPersonalPhotographerInVideoModeSupported",
                    "CAMFeatureDevelopmentAlwaysShowPersonalPhotographerCaptureButton",
                ],
                minOSMajor: 27),
        // Developer
        // Line F1 (S-11 status-bar preference catalog): the
        // remaining entries of the 17-key catalog (the build-version,
        // RSSI and single-tap entries already live above). New
        // domains are plain Library/Preferences files and go through
        // the same PlistStore snapshot/read-back/restore path. The
        // UIKit build-version entry writes UIStatusBarShowBuildVersion
        // under a distinct catalog identity (prefKey), so it does not
        // collide with the global-domain entry of the same key.
        SBTweak(key: "STUIStatusBarShowsCellularTypeWithWiFi", domain: .systemStatusUI, group: "Status Bar",
                titleKey: "Show cellular type with Wi-Fi",
                detailKey: "Shows the cellular type in the status bar while on Wi-Fi."),
        SBTweak(key: "STUIStatusBarAlwaysShowRegulatoryBluetoothIndicator", domain: .systemStatusUI, group: "Status Bar",
                titleKey: "Always show Bluetooth indicator",
                detailKey: "Always shows the regulatory Bluetooth status indicator."),
        SBTweak(key: "SBShowRingerState", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show ringer state",
                detailKey: "Shows the silent/ringer state in the status bar."),
        SBTweak(key: "SBShouldSupportVerticalBars", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Support vertical bars",
                detailKey: "Enables the vertical status-bar layout where supported."),
        SBTweak(key: "SBShowStatusBarOverridesForRecording", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Show recording status bar override",
                detailKey: "Shows the status bar override indicator while the screen is being recorded."),
        SBTweak(key: "SBSuppressScreenSharingStatusBarOverridePreferenceKey", domain: .globalPreferences, group: "Status Bar",
                titleKey: "Hide screen-sharing status bar override",
                detailKey: "Suppresses the status bar override that appears on this device during screen sharing."),
        SBTweak(key: "STEnableInternalBundles", domain: .systemStatus, group: "Status Bar",
                titleKey: "Status bar: internal bundles",
                detailKey: "Enables internal status-bar item bundles."),
        SBTweak(key: "STEnableUnknownBundles", domain: .systemStatus, group: "Status Bar",
                titleKey: "Status bar: unknown bundles",
                detailKey: "Enables unknown status-bar item bundles."),
        SBTweak(key: "STEnableUnknownBackgroundActivities", domain: .systemStatus, group: "Status Bar",
                titleKey: "Status bar: unknown background activities",
                detailKey: "Shows unknown background-activity status items."),
        SBTweak(key: "STEnableUnknownStatusItems", domain: .systemStatus, group: "Status Bar",
                titleKey: "Status bar: unknown items",
                detailKey: "Shows unknown status-bar items."),
        SBTweak(key: "CCPerformanceTraceSBIconVisibility", domain: .ccPerformanceTrace, group: "Status Bar",
                titleKey: "Performance-trace status icon",
                detailKey: "Shows the Control Center performance-trace indicator in the status bar.",
                onValue: 1,
                prefKey: "SBIconVisibility"),
        SBTweak(key: "UIKitStatusBarShowBuildVersion", domain: .uiKit, group: "Status Bar",
                titleKey: "Show build number in UIKit apps",
                detailKey: "Shows the iOS build number in the status bar of UIKit apps.",
                prefKey: "UIStatusBarShowBuildVersion"),
        SBTweak(key: "StatusBarHidesDate", domain: .uiKit, group: "Status Bar",
                titleKey: "Hide date in status bar (iPad)",
                detailKey: "Hides the date in the iPad status bar of UIKit apps."),
        SBTweak(key: "StatusBarHidesAMPM", domain: .uiKit, group: "Status Bar",
                titleKey: "Hide AM/PM in status bar (iPad)",
                detailKey: "Hides the AM/PM suffix in the iPad status bar of UIKit apps."),
        // Line F1 (2-24): outer-refraction glass key in the global
        // domain, as in the Erosion GlobalPrefs write set.
        SBTweak(key: "SolariumDisableOuterRefraction", domain: .globalPreferences, group: "Liquid Glass",
                titleKey: "Disable outer refraction",
                detailKey: "Removes the outer edge refraction on Liquid Glass surfaces."),
        SBTweak(key: "showInternalWidgets", domain: .chronod, group: "Developer",
                titleKey: "Show hidden internal system widgets",
                detailKey: "Unlocks internal system diagnostic widgets in the Home Screen widget gallery."),
        SBTweak(key: "MetalForceHudEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Metal performance HUD",
                detailKey: "Forces the Metal performance overlay on apps that render with Metal."),
        SBTweak(key: "AccessoryDeveloperEnabled", domain: .globalPreferences, group: "Developer",
                titleKey: "Accessory developer mode",
                detailKey: "Enables the accessory developer options."),
    ]

    /// On iOS 27+, `/private/var/mobile/Library/Preferences/com.apple.springboard.plist`
    /// is unwritable from a sandboxed app and SpringBoard does not pick up its keys
    /// from `.GlobalPreferences.plist`. Show only `.GlobalPreferences` tweaks on iOS 27+.
    static var springboardDomainWritable: Bool {
        !ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    static var availableTweaks: [SBTweak] {
        let base = springboardDomainWritable ? tweaks : tweaks.filter { $0.domain != .springboard }
        return base.filter { DeviceFilter.matches($0) }
    }

    static var availableGroups: [String] {
        let active = Set(availableTweaks.map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func availableTweaks(for domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks.filter { domains.contains($0.domain) }
    }

    static func availableGroups(for domains: Set<PlistDomain>) -> [String] {
        let active = Set(availableTweaks(for: domains).map(\.group))
        return groups.filter { active.contains($0) }
    }

    static func tweaks(in group: String, domains: Set<PlistDomain>) -> [SBTweak] {
        availableTweaks(for: domains).filter { $0.group == group }
    }

    static func tweaks(in group: String) -> [SBTweak] {
        availableTweaks.filter { $0.group == group }
    }

    static func tweaks(for domain: PlistDomain) -> [SBTweak] {
        availableTweaks.filter { $0.domain == domain }
    }
}

/// One verified read per visible dependency. Never infer "off" from a missing domain.
enum SpringBoardReadPlan {
    static let displayed = SBCatalog.availableTweaks.filter { !$0.internalOnly }
    static let groupItems = Dictionary(grouping: displayed, by: \.group)
    static let groups = SBCatalog.groups.filter { groupItems[$0] != nil }
    static let domains = Set(displayed.map(\.domain))

    static func dependencies(_ controls: [SBTweak], includeSpringboard: Bool) -> [PlistDomain] {
        let used = Set(controls.flatMap { [$0.domain] + $0.companionDomains })
        return PlistDomain.allCases.filter { used.contains($0) && (includeSpringboard || $0 != .springboard) }
    }

    static func snapshot(_ controls: [SBTweak], includeSpringboard: Bool,
                         read: (PlistDomain) throws -> [String: Any],
                         progress: (Int, Int) -> Void) throws -> [String: Bool] {
        let sources = dependencies(controls, includeSpringboard: includeSpringboard)
        var dicts: [PlistDomain: [String: Any]] = [:]
        for (index, domain) in sources.enumerated() {
            try Task.checkCancellation()
            progress(index, sources.count)
            dicts[domain] = try read(domain)
        }
        try Task.checkCancellation()
        var result = [String: Bool]()
        for tweak in controls {
            let dependencies = [tweak.domain] + tweak.companionDomains.filter { includeSpringboard || $0 != .springboard }
            result[tweak.key] = try dependencies.allSatisfy { domain in
                guard let values = dicts[domain] else { throw CocoaError(.fileReadCorruptFile) }
                let current = values[tweak.effectiveKey]
                if let expected = tweak.onValue as? Bool { return (current as? Bool) == expected }
                if tweak.onValue is Int { return ((current as? Int) ?? 0) != 0 }
                if tweak.onValue != nil { return current != nil }
                return (current as? Bool) ?? false
            }
        }
        return result
    }
}

@MainActor
final class SpringBoardModel: ObservableObject {
    /// Desired on/off state per key, seeded from disk.
    @Published var state: [String: Bool] = [:]
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var loaded = false
    @Published var diagnostics = ""
    /// Set when an apply succeeded, so the view can offer a NeoSpring respring.
    @Published var suggestRespring = false

    private var baseline: [String: Bool] = [:]

    // Metadata queries used to touch the filesystem repeatedly inside List.body.
    struct BackupStatus: Sendable {
        let exists: Bool
        let latest: Date?
        let channel: String
    }
    @Published private(set) var backup: BackupStatus?
    @Published private(set) var metadataIssue = false
    @Published private(set) var metadataRequest = UUID()
    @Published private(set) var readError: String?
    @Published private(set) var reading = false
    @Published private(set) var progress = ""
    @Published private(set) var readMilliseconds: Int?
    private var readID = UUID()
    private nonisolated static let reader = DispatchSemaphore(value: 1)
    private nonisolated static let backupReader = DispatchSemaphore(value: 1)

    var dirty: Bool { loaded && state != baseline }
    func hasChange(_ key: String) -> Bool { loaded && state[key] != baseline[key] }

    private func requestMetadata() {
        backup = nil
        metadataIssue = false
        metadataRequest = UUID()
    }

    func refreshBackup() async {
        guard loaded, !busy else { return }
        let request = metadataRequest
        let result: Result<BackupStatus, Error> = await WorkDeadline.run(stage: L("Backup"), seconds: 8) {
            guard Self.backupReader.wait(timeout: .now()) == .success else { throw CocoaError(.fileReadUnknown) }
            defer { Self.backupReader.signal() }
            let store = PlistStore.shared
            let sources = SpringBoardReadPlan.dependencies(SpringBoardReadPlan.displayed,
                                                           includeSpringboard: SBCatalog.springboardDomainWritable)
            var exists = false
            var latest: Date?
            for domain in sources {
                try Task.checkCancellation()
                if store.hasBackup(domain) {
                    exists = true
                    if let date = store.backupDate(domain), latest == nil || date > (latest ?? .distantPast) {
                        latest = date
                    }
                }
            }
            return BackupStatus(exists: exists, latest: latest, channel: store.accessMethod)
        }
        guard !Task.isCancelled, loaded, metadataRequest == request else { return }
        backup = try? result.get()
        metadataIssue = backup == nil
    }

    func load(force: Bool = false) async {
        guard !busy, !reading, !loaded || (force && !dirty) else { return }
        let ticket = UUID()
        readID = ticket
        loaded = false
        reading = true
        readError = nil
        progress = ""
        let start = ProcessInfo.processInfo.systemUptime
        defer { reading = false }
        let update: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor [weak self] in
                guard let self, self.readID == ticket, self.reading else { return }
                self.progress = "\(done) / \(total)"
            }
        }
        let result: Result<[String: Bool], Error> = await WorkDeadline.run(stage: L("SpringBoard"), seconds: 15) {
            guard Self.reader.wait(timeout: .now()) == .success else { throw CocoaError(.fileReadUnknown) }
            defer { Self.reader.signal() }
            let store = PlistStore.shared
            return try SpringBoardReadPlan.snapshot(SpringBoardReadPlan.displayed,
                includeSpringboard: SBCatalog.springboardDomainWritable, read: { domain in
                    try store.verifiedDictionary(for: domain)
                }, progress: update)
        }
        guard !Task.isCancelled else { return }
        readMilliseconds = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        switch result {
        case .success(let snapshot):
            state = snapshot
            baseline = snapshot
            loaded = true
            requestMetadata()
            FacetLog.shared.append("[springboard] loaded \(snapshot.count) toggles from system plists")
        case .failure(let error):
            readError = error is WorkDeadline.TimeoutError
                ? LilaCopy.localized("读取超时。当前值未确认，稍后可重新读取。", "Read timed out. Values are unconfirmed; retry shortly.")
                : LilaCopy.localized("部分偏好未读到，已暂停编辑。请核对设备读取权限后重试。", "Some preferences were not read. Check device access and retry before editing.")
            FacetLog.shared.append("[springboard] load aborted: a preference domain could not be read; state left untouched")
        }
    }

    func apply(domains: Set<PlistDomain> = Set(PlistDomain.allCases)) async {
        guard !busy, loaded, dirty, !reading else { return }
        busy = true
        busyTitle = L("Applying changes…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let desired = state
        let base = baseline
        let store = PlistStore.shared
        let targetDomains = PlistDomain.allCases.filter { domains.contains($0) }

        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var usedFallback = false
                // Expand the caller's primary-domain set with the
                // companion domains of the tweaks it covers, so a
                // paired write lands in both domains (the springboard
                // companion is skipped where that domain is not
                // writable, mirroring load()).
                let sbWritable = SBCatalog.springboardDomainWritable
                var perDomainChanges: [PlistDomain: [String: Any?]] = [:]
                for tweak in SBCatalog.availableTweaks
                where domains.contains(tweak.domain) && desired[tweak.key] != base[tweak.key] {
                    let writeDomains = ([tweak.domain] + tweak.companionDomains).filter {
                        sbWritable || $0 != .springboard
                    }
                    for domain in writeDomains {
                        var changes = perDomainChanges[domain] ?? [:]
                        // updateValue keeps an explicit nil in the dictionary; a
                        // plain subscript assignment of nil would drop the key.
                        if desired[tweak.key] == true {
                            changes.updateValue(tweak.onValue ?? true, forKey: tweak.effectiveKey)
                            for extra in tweak.companionKeys {
                                changes.updateValue(true, forKey: extra)
                            }
                        } else {
                            changes.updateValue(Optional<Any>.none, forKey: tweak.effectiveKey)
                            for extra in tweak.companionKeys {
                                changes.updateValue(Optional<Any>.none, forKey: extra)
                            }
                        }
                        perDomainChanges[domain] = changes
                    }
                }
                for domain in targetDomains + perDomainChanges.keys.filter({ !targetDomains.contains($0) }) {
                    guard let changes = perDomainChanges[domain], !changes.isEmpty else { continue }
                    if try store.write(domain, changes: changes, owner: .springBoard, log: { collector.add($0) }) {
                        usedFallback = true
                    }
                }
                return .success(usedFallback)
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value

        busy = false
        requestMetadata()
        log = collector.snapshot
        switch result {
        case .success(let requiresReboot):
            for tweak in SBCatalog.availableTweaks(for: domains) {
                baseline[tweak.key] = desired[tweak.key]
            }
            suggestRespring = !requiresReboot
            if requiresReboot {
                alertMessage = L("Changes written directly to disk. Reboot your device immediately without respringing — cfprefsd ignores disk writes on respring and may overwrite them.")
            } else {
                alertMessage = L("Changes written. Refresh SpringBoard to apply them.")
            }
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
    }

    func restoreOriginal(domains: Set<PlistDomain> = Set(PlistDomain.allCases)) async {
        guard !busy, loaded, !reading, backup?.exists == true else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "springboard")
        let store = PlistStore.shared
        // Companion domains hold copies of the same keys, so the
        // restore set expands to them as well (each domain's restore
        // stays scoped to the keys actually written into it).
        let expandedDomains = Set(domains).union(
            SBCatalog.availableTweaks.filter { domains.contains($0.domain) }
                .flatMap(\.companionDomains))
        let targetDomains = PlistDomain.allCases.filter { expandedDomains.contains($0) }
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var usedFallback = false
                for domain in targetDomains where store.hasBackup(domain) {
                    let primaryKeys = SBCatalog.tweaks(for: domain)
                        .flatMap { [$0.effectiveKey] + $0.companionKeys }
                    let companionKeys = SBCatalog.availableTweaks
                        .filter { $0.companionDomains.contains(domain) && domains.contains($0.domain) }
                        .flatMap { [$0.effectiveKey] + $0.companionKeys }
                    let keys = Set(primaryKeys + companionKeys)
                    guard !keys.isEmpty else { continue }
                    if try store.restore(domain, keys: keys, owner: .springBoard, log: { collector.add($0) }) {
                        usedFallback = true
                    }
                }
                guard usedFallback else {
                    throw PlistStoreError.io(LilaCopy.localized(
                        "本页没有可还原的备份。", "This page has no backup to restore."))
                }
                return .success(usedFallback)
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let requiresReboot):
            loaded = false
            await load()
            suggestRespring = !requiresReboot
            if requiresReboot {
                alertMessage = L("Original preferences restored on disk. Reboot your device immediately without respringing so cfprefsd loads the restored file.")
            } else {
                alertMessage = L("Original preferences restored. Refresh SpringBoard to apply.")
            }
        case .failure(let error):
            suggestRespring = false
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Running diagnostics…")
        let text = await Task.detached { PlistStore.shared.diagnostics() }.value
        diagnostics = text
        busy = false
    }
}
