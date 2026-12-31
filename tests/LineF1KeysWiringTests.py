# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-F1 key batches.

Pins the invariants of the F1 integration:
- the companion-domain mechanism (companionDomains / prefKey /
  effectiveKey) exists on SBTweak and is honoured by the model's
  load, apply and restore paths;
- the new preference domains are registered in PlistStore;
- every F1 catalog key appears exactly once in the catalog it
  belongs to (dedup: the fly-in key covers both the Facet batch
  and Erosion 2-26, the shortcut-truncation key both the Facet
  batch and Samae S-13);
- the two numeric slider keys of the S-13 batch stay out of the
  boolean catalog (documented exclusion, not an omission);
- the S-10 hide switches are wired end to end (config fields,
  archive disabled entries incl. tethering, strict validation,
  page toggles);
- the new UI strings go through the localization pipeline
  (source table plus all eight shipped locale tables);
- the sources are credited in both third-party notice files.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPRINGBOARD = ROOT / "LilaShift" / "Facet" / "Core" / "SpringBoard.swift"
PLISTSTORE = ROOT / "LilaShift" / "Facet" / "Core" / "PlistStore.swift"
STATUS_STORE = ROOT / "LilaShift" / "Facet" / "Core" / "StatusBarStore.swift"
STATUS_ARCHIVE = ROOT / "LilaShift" / "Facet" / "Core" / "StatusBarArchive.swift"
STATUS_TOOL = ROOT / "LilaShift" / "Facet" / "App" / "StatusBarTool.swift"
UIKIT = ROOT / "LilaShift" / "R2UIKitKeys.swift"
GEN_LOC = ROOT / "scripts" / "generate_localization.py"
NOTICES_MD = ROOT / "THIRD_PARTY_NOTICES.md"
NOTICES_TXT = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"

FACET11 = [
    "SBShowRSSI",
    "SBStatusBarSingleTapOpensControlCenter",
    "SBSuppressNoSimAlert",
    "SBAllowNotificationsDuringScreenSharing",
    "SBForceAllAppsToSupportLimitedResizing",
    "SBDisableIconFlyInAnimation",
    "SBDisableSnapshots",
    "SBDisableParallax",
    "SBSuppressAppShortcutTruncation",
    "EnableWakeGestureHaptic",
    "showInternalWidgets",
]

S13 = [
    "SBHomeLargeIcons",
    "SBDisableLiveIcons",
    "SBEnableHomeScreenWallpaperDimming",
    "SBAppLibraryInDockEnabled",
    "SBHomeSidebarIsPinned",
    "SBDisableIdleSleep",
    "SBAllowScreenLongevityAutoDim",
    "SBDisableAutoDim",
    "SBLowBatteryLevel",
]

S11_EXTRA = [
    "STUIStatusBarShowsCellularTypeWithWiFi",
    "STUIStatusBarAlwaysShowRegulatoryBluetoothIndicator",
    "SBShowRingerState",
    "SBShouldSupportVerticalBars",
    "SBShowStatusBarOverridesForRecording",
    "SBSuppressScreenSharingStatusBarOverridePreferenceKey",
    "STEnableInternalBundles",
    "STEnableUnknownBundles",
    "STEnableUnknownBackgroundActivities",
    "STEnableUnknownStatusItems",
    "SBIconVisibility",
    "UIKitStatusBarShowBuildVersion",
    "StatusBarHidesDate",
    "StatusBarHidesAMPM",
]

CAMERA25 = [
    "CAMUserPreferenceEnableProResControl",
    "CAMUserPreferenceEnableLinearDNGControl",
    "CAMUserPreferenceEnablePhotoFormatControl",
    "CAMUserPreferenceEnablePALVideoFormats",
    "CAMUserPreferenceEnableResponsiveShutter",
    "CAMUserPreferenceEnhancedVideoStabilization",
    "CAMUserPreferenceActionModeLowLightEnabled",
    "CAMUserPreferenceAutoLowLightVideoEnabled",
    "CAMUserPreferenceMixAudioWithOthers",
    "CAMUserPreferenceAudioWindRemoval",
    "CAMUserPreferenceLockWhiteBalanceDuringVideoRecording",
    "CAMUserPreferenceContentAwareDistortionCorrection",
    "CAMUserPreferenceMirrorFrontCameraCaptures",
    "CAMUserPreferenceEnableSemanticDevelopment",
    "CAMUserPreferenceEnableDepthSuggestion",
    "CAMUserPreferenceHDR10BitVideoEnabled",
    "CAMUserPreferenceEnableSuperWideAutoMacro",
    "CAMUserPreferenceShowImageAnalysis",
    "CAMUserPreferenceModernHDRBehavior",
    "CAMUserPreferenceModernHDRKeepNormalPhoto",
    "CAMUserPreferencesWantsSmartFramingAutoZoomDefault",
    "CAMUserPreferencesWantsSmartFramingAutoRotationDefault",
    "CAMUserPreferenceEnableLockAsShutter",
    "CAMUserPreferenceDebugTransientAssets",
    "CAMUserPreferenceDebugBurstRespectsEncodingSettings",
]

UIKIT8 = [
    "DisableControlSymbolAnimations",
    "FloatingTabBarExtendBarHeight",
    "NavigationBarBackButtonShowsContextMenu",
    "UIBarsApplyChromelessEverywhere",
    "UIEnableParallaxEffects",
    "UIForceFluidParallaxEnabled",
    "UIForceSearchHostedInNavigationBar",
    "UIUseAugmentedPopGesture",
]


def read(path):
    return path.read_text(encoding="utf-8")


class LineF1KeysWiringTests(unittest.TestCase):
    def test_new_domains_registered(self):
        store = read(PLISTSTORE)
        for decl in [
            'case chronod = "com.apple.chronod"',
            'case coreMotion = "com.apple.coremotion"',
            'case uiKit = "com.apple.UIKit"',
            'case systemStatus = "com.apple.systemstatus"',
            'case systemStatusUI = "com.apple.SystemStatusUI"',
            'case ccPerformanceTrace = "com.apple.control-center.PerformanceTraceModule"',
        ]:
            self.assertIn(decl, store)

    def test_companion_mechanism_on_tweak_and_model(self):
        sb = read(SPRINGBOARD)
        self.assertIn("var companionDomains: [PlistDomain] = []", sb)
        self.assertIn("var prefKey: String? = nil", sb)
        self.assertIn("var effectiveKey: String { prefKey ?? key }", sb)
        # Load requires every writable domain to agree; apply and
        # restore expand to companion domains.
        self.assertIn("let dependencies = [tweak.domain] + tweak.companionDomains.filter", sb)
        self.assertIn("result[tweak.key] = try dependencies.allSatisfy { domain in", sb)
        self.assertIn("let current = values[tweak.effectiveKey]", sb)
        self.assertIn("([tweak.domain] + tweak.companionDomains)", sb)
        self.assertIn("expandedDomains", sb)
        self.assertIn("forKey: tweak.effectiveKey", sb)

    def test_facet11_keys_exactly_once(self):
        sb = read(SPRINGBOARD)
        for key in FACET11:
            self.assertEqual(sb.count(f'SBTweak(key: "{key}"'), 1, key)

    def test_s13_keys_exactly_once_and_sliders_excluded(self):
        sb = read(SPRINGBOARD)
        for key in S13:
            self.assertEqual(sb.count(f'SBTweak(key: "{key}"'), 1, key)
        self.assertIn('onValue: 20', sb)
        # Numeric slider keys stay out of the boolean catalog.
        self.assertNotIn('SBTweak(key: "SBMainDisplayDarkeningPercentage"', sb)
        self.assertNotIn('SBTweak(key: "SBScreenLongevityDimInterval"', sb)

    def test_s11_keys_and_prefkey_identity(self):
        sb = read(SPRINGBOARD)
        for key in S11_EXTRA:
            self.assertEqual(sb.count(f'SBTweak(key: "{key}"'), 1, key)
        self.assertIn('prefKey: "UIStatusBarShowBuildVersion"', sb)
        self.assertIn('SBTweak(key: "CCPerformanceTraceSBIconVisibility", domain: .ccPerformanceTrace', sb)

    def test_camera25_keys_exactly_once(self):
        sb = read(SPRINGBOARD)
        for key in CAMERA25:
            self.assertEqual(sb.count(f'SBTweak(key: "{key}"'), 1, key)

    def test_solarium_outer_refraction_key(self):
        sb = read(SPRINGBOARD)
        self.assertEqual(sb.count('SBTweak(key: "SolariumDisableOuterRefraction"'), 1)
        self.assertIn('domain: .globalPreferences, group: "Liquid Glass"', sb)

    def test_s10_hide_switches_end_to_end(self):
        config = read(STATUS_STORE)
        archive = read(STATUS_ARCHIVE)
        tool = read(STATUS_TOOL)
        for field in ["hideWiFi", "hideCellular", "hideBattery", "hideClock", "hideTethering"]:
            self.assertIn(f"var {field} = false", config)
            self.assertIn(f"config.{field}", archive)
        self.assertIn('"tetheringEntry": "STStatusBarDataTetheringEntry"', archive)
        self.assertIn("StrictTetheringEntry", archive)
        self.assertIn("addDisabledTetheringEntry", archive)
        for title in ["Hide Wi-Fi", "Hide Cellular", "Hide Battery", "Hide Clock", "Hide Personal Hotspot"]:
            self.assertIn(f'L("{title}")', tool)

    def test_uikit8_keys(self):
        uikit = read(UIKIT)
        for key in UIKIT8:
            self.assertEqual(uikit.count(f'.init(key: "{key}", kind: .bool)'), 1, key)

    def test_new_strings_in_localization_pipeline(self):
        gen = read(GEN_LOC)
        titles = [
            "Hide Wi-Fi", "Hide Personal Hotspot",
            "Show numeric signal RSSI (dBm)",
            "Single-tap status bar opens Control Center",
            "Large app icons", "Low battery warning level",
            "Show ringer state", "Hide AM/PM in status bar (iPad)",
            "ProRes video control", "Disable outer refraction",
            "Notifications", "Home Screen", "Liquid Glass",
        ]
        for title in titles:
            self.assertIn(f"\n{title}\t", gen)
            for locale in ["es", "fa", "ja", "ko", "ru", "vi", "zh-Hant-HK", "zh-Hant-TW"]:
                table = json.loads(read(ROOT / "localization" / f"{locale}.json"))
                self.assertIn(title, table, f"{locale}: {title}")

    def test_notices_register_f1_sources_in_both_files(self):
        for path in [NOTICES_MD, NOTICES_TXT]:
            text = read(path)
            self.assertIn("Line F1 key batches and tweak completion", text)
            self.assertIn("SolariumDisableOuterRefraction", text)
        self.assertEqual(read(NOTICES_MD), read(NOTICES_TXT))


if __name__ == "__main__":
    unittest.main()
