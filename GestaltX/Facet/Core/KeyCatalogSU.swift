// SPDX-License-Identifier: GPL-3.0-only
//
//  KeyCatalogSU.swift
//  Line F2 batch S-14: the full software-update preference
//  directory (com.apple.softwareupdateservicesd plus its two
//  sibling domains), extracted key-by-key from the GPL-3.0 source
//  catalog (see THIRD_PARTY_NOTICES, key-batch catalog entry).
//  111 keys in 10 groups. The user-visible groups (Coming Soon
//  Tip, Update UI State) lead the catalog order in
//  KeyCatalog.groups; the testing groups that carry keys such as
//  SUFakeInstallFailure (Advanced & Testing) and the
//  SUSpaceOverride* family (Space & Reserve) are marked
//  diagnostic there and start collapsed on the page.

import Foundation

extension KeyCatalog {
    static let softwareUpdateEntries: [KeyCatalogEntry] = [

        // Auto Update
        KeyCatalogEntry(key: "SUAutoDownloadDeletedBuild", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto download deleted build", detailKey: "Enabled auto download of deleted builds"),
        KeyCatalogEntry(key: "SUAutoDownloadOverrideInterval", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto download override interval", detailKey: "Overrides the auto download interval to a specified number of seconds", kind: .integer),
        KeyCatalogEntry(key: "SUAutoInstallRetryDelay", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install retry delay", detailKey: "Delay before scheduling another auto installation", kind: .integer),
        KeyCatalogEntry(key: "SUAutoInstallSecurityResponse", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install security response", detailKey: "Auto install Rapid Security Response"),
        KeyCatalogEntry(key: "SUAutoInstallSecurityResponseForceOff", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install security response force OFF", detailKey: "Forces the auto install Rapid Security Reponse setting OFF for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutoInstallSecurityResponseForceOn", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install security response force ON", detailKey: "Forces the auto install Rapid Security Reponse setting ON for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutoInstallSecurityResponse_prev", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install security response (previous)", detailKey: "Auto install Rapid Security Response (previous user specified setting). Probably not what you're looking for. You likely want to use SUAutoInstallSecurityResponse"),
        KeyCatalogEntry(key: "SUAutoInstallSystemDataFiles", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install system data files", detailKey: "Auto install system and data files"),
        KeyCatalogEntry(key: "SUAutoInstallSystemDataFilesForceOff", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install system data files force OFF", detailKey: "Forces the auto install system and data files setting OFF for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutoInstallSystemDataFilesForceOn", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto install system data files force ON", detailKey: "Forces the auto install system and data files setting ON for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutoSUEndDelta", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto SU end delta", detailKey: "Sets automatic installation end time to N seconds after prepare completes", kind: .integer),
        KeyCatalogEntry(key: "SUAutoSUStartDelta", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto SU start delta", detailKey: "Sets automatic installation start time to N seconds after prepare completes.", kind: .integer),
        KeyCatalogEntry(key: "SUAutoSUUnlockEndDelta", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto SU unlock end delta", detailKey: "Sets automatic installation unlock end time to N seconds after prepare completes", kind: .integer),
        KeyCatalogEntry(key: "SUAutoSUUnlockStartDelta", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto SU unlock start delta", detailKey: "Sets automatic installation unlock start time to N seconds after prepare completes", kind: .integer),
        KeyCatalogEntry(key: "SUAutoScanOverrideInterval", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto scan override interval", detailKey: "Overrides the auto scan interval to a specified number of seconds", kind: .integer),
        KeyCatalogEntry(key: "SUAutoUpdateForceOff", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto update force OFF", detailKey: "Forces the auto install setting OFF for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutoUpdateForceOn", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Auto update force ON", detailKey: "Forces the auto install setting ON for client option and asset attribute"),
        KeyCatalogEntry(key: "SUAutomaticUpdateV2Enabled", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Automatic update V2 enabled", detailKey: "Enables/Disabled automatic update client setting"),
        KeyCatalogEntry(key: "SUAutomaticUpdateV2Enabled_prev", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Automatic update V2 enabled (previous)", detailKey: "Enables/Disabled automatic update client setting (previous user specified setting). Probably not what you're looking for. You likely want to use SUAutomaticUpdateV2Enabled"),
        KeyCatalogEntry(key: "SUBannerDelay", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Banner delay", detailKey: "Sets the delay value in seconds for presenting auto update banner (30 minutes by default)", kind: .integer),
        KeyCatalogEntry(key: "SUBuddyInitiatedScan", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Buddy initiated scan", detailKey: "If set to true, scans will be buddy-initiated"),
        KeyCatalogEntry(key: "SUDisableAutoDownload", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Disable auto download", detailKey: "Disabled automatic downloads of software update assets"),
        KeyCatalogEntry(key: "SUDisableAutoDownloadJitter", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Disable auto download jitter", detailKey: "If set to true, disable jitter for auto downloads"),
        KeyCatalogEntry(key: "SUDisableAutoInstallJitter", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Disable auto install jitter", detailKey: "If set to true, disable jitter for auto installations"),
        KeyCatalogEntry(key: "SUInboxUpdaterdInitiatedScan", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Inbox updaterd initiated scan", detailKey: "if set to true, scans will be initiated with inboxupdaterd"),
        KeyCatalogEntry(key: "SUScanWeeklyInternally", domain: .softwareUpdateServices, group: "Auto Update", titleKey: "Scan weekly internally", detailKey: "Changes the auto scan interval to once a week for internal builds"),
        // Install & Delay
        KeyCatalogEntry(key: "SUDelayInMinutes", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Delay in minutes", detailKey: "Sets the managed update delay period interval to be in minutes instead of days"),
        KeyCatalogEntry(key: "SUDisbaleFullReplacementFallback", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Disable full replacement fallback", detailKey: "Disabled full replacement fallback if prepare fails with patching error"),
        KeyCatalogEntry(key: "SUForceFullReplacement", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Force full replacement", detailKey: "Forces the device to only return full replacement update assets"),
        KeyCatalogEntry(key: "SUShouldDelayUpdates", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Should delay updates", detailKey: "Enables managed update delay period"),
        KeyCatalogEntry(key: "SUSkipApply", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Skip apply", detailKey: "If set to true, skip the apply phase."),
        KeyCatalogEntry(key: "SUSkipDownload", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Skip download", detailKey: "If set to true, skip the download and the apply phases."),
        KeyCatalogEntry(key: "SUUpdateDelayInterval", domain: .softwareUpdateServices, group: "Install & Delay", titleKey: "Update delay interval", detailKey: "Sets the managed update delay period to specified number of days. Requires SUShouldDelayUpdates = true", kind: .integer),
        // Version & MDM
        KeyCatalogEntry(key: "SUAllowSameBuildUpdates", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Allow same build updates", detailKey: "Allows device to update to the same build version as currently installed version"),
        KeyCatalogEntry(key: "SUCheckForUpdateFromFactory", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Check for update from factory", detailKey: "Sets mandatory update dictionary value SUMandatoryUpdateCheckForUpdateFromFactory"),
        KeyCatalogEntry(key: "SUCheckForUpdateOnErase", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Check for update on erase", detailKey: "Sets mandatory update dictionary value SUMandatoryUpdateCheckForUpdateOnErase"),
        KeyCatalogEntry(key: "SUDisableAvailabilityAlerts", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Disable availability alerts", detailKey: "Disabled SU availability alerts"),
        KeyCatalogEntry(key: "SUDisableBuildNumberComparison", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Disable build number comparison", detailKey: "Disables build version number comparison"),
        KeyCatalogEntry(key: "SUDisableManagedRequest", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Disable managed request", detailKey: "Disables managed update requests"),
        KeyCatalogEntry(key: "SUMDMSoftwareUpdatePath", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "MDM software update path", detailKey: "Sets the MDM user initiated scan SU path 0 = Default 1 = slow lane 2 = fast lane", kind: .integer),
        KeyCatalogEntry(key: "SUQueryCustomerBuilds", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Query customer builds", detailKey: "If set to true, MobileAsset query for SU, brain and doc asset will have NULL ReleaseType"),
        KeyCatalogEntry(key: "SURequestedPMV", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Requested PMV", detailKey: "Simulates an MDM administrator pushing a requested product marketing version", kind: .text),
        KeyCatalogEntry(key: "SUUpdateRequiredFromFactory", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Update required from factory", detailKey: "Sets mandatory update dictionary value SUMandatoryUpdateRequiredFromFactory"),
        KeyCatalogEntry(key: "SUUpdateRequiredOnErase", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Update required on erase", detailKey: "Sets mandatory update dictionary value SUMandatoryUpdateRequiredOnErase"),
        KeyCatalogEntry(key: "SUUseEmptyPatches", domain: .softwareUpdateServices, group: "Version & MDM", titleKey: "Use empty patches", detailKey: "If set to true, MobileAsset query for SU, brain and doc asset will use Empty ReleaseType"),
        // Splat & Rollback
        KeyCatalogEntry(key: "SUAllowSameSplatUpdate", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Allow same splat update", detailKey: "Allow updating Splat to the same version as currently installed splat"),
        KeyCatalogEntry(key: "SUAllowSplatUpdate", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Allow splat update", detailKey: "Allow Splat software updates"),
        KeyCatalogEntry(key: "SUAlternateAudience", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Alternate audience", detailKey: "If set, use this audience to perform the alternate scan", kind: .text),
        KeyCatalogEntry(key: "SUAlwaysPromoteAlternate", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Always promote alternate", detailKey: "If set to true, always promote the alternate update"),
        KeyCatalogEntry(key: "SUDisableAlternateScan", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Disable alternate scan", detailKey: "If set to true, disable the alternate scan"),
        KeyCatalogEntry(key: "SUDisableRollback", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Disable rollback", detailKey: "Disabled Splat rollback"),
        KeyCatalogEntry(key: "SUDisableSplombo", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Disable splombo", detailKey: "If set to false, enable splombo"),
        KeyCatalogEntry(key: "SUFakeSplatInstalled", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Fake splat installed", detailKey: "Fake Splat installed"),
        KeyCatalogEntry(key: "SUOverrideSplatComboBuildVersion", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Override splat combo build version", detailKey: "Set to override the build version of the associated splat for a splombo", kind: .text),
        KeyCatalogEntry(key: "SUPreferencesSuggestedRollbackSplatVersion", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Preferences suggested rollback splat version", detailKey: "Suggested rollback splat version", kind: .text),
        KeyCatalogEntry(key: "SUSplatFollowUpDelayOverride", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Splat follow up delay override", detailKey: "Override the 7-day follow-up delay for splat-only updates (in seconds). For testing purposes only.", kind: .integer),
        KeyCatalogEntry(key: "SUSplatScanInterval", domain: .softwareUpdateServices, group: "Splat & Rollback", titleKey: "Splat scan interval", detailKey: "Auto-scan interval for splat updates", kind: .integer),
        // Space & Reserve
        KeyCatalogEntry(key: "SUDisablePurgeOnNewerUpdateFound", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Disable purge on newer update found", detailKey: "If set to true, prepared updates will not be purged if a newer update is located"),
        KeyCatalogEntry(key: "SUSoftwareUpdateReserveDisabled", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Software update reserve disabled", detailKey: "Enable/Disable the reserve space feature"),
        KeyCatalogEntry(key: "SUSoftwareUpdateReserveSize", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Software update reserve size", detailKey: "override the reserve size for software update on the device", kind: .integer),
        KeyCatalogEntry(key: "SUSpaceOverrideCleanupTime", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override cleanup time", detailKey: "Number of seconds for the cleanup to finish; even => success; odd => failure.", kind: .integer),
        KeyCatalogEntry(key: "SUSpaceOverrideHaveEnoughSpace", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override have enough space", detailKey: "If set to false, the device will report an error of insufficient space"),
        KeyCatalogEntry(key: "SUSpaceOverrideMaxPSUSOptionalSize", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override max PSUS optional size", detailKey: "Number of bytes allowed to stage psus optional assets", kind: .integer),
        KeyCatalogEntry(key: "SUSpaceOverrideNeedAppOffload", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override need app offload", detailKey: "If set to true, AppOffload will be needed (if enabled)"),
        KeyCatalogEntry(key: "SUSpaceOverrideNeedCacheDelete", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override need cache delete", detailKey: "If set to true, CacheDelete will be needed (if enabled)"),
        KeyCatalogEntry(key: "SUSpaceOverrideNeedMobileAssetSuspend", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Space override need mobile asset suspend", detailKey: "If set to true, MobileAssetSuspend will be needed (if enabled)"),
        KeyCatalogEntry(key: "SUSystemGrowthMarginSize", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "System growth margin size", detailKey: "override the system growth estiamtion of the new software update", kind: .integer),
        KeyCatalogEntry(key: "SUUseSpaceOverrides", domain: .softwareUpdateServices, group: "Space & Reserve", titleKey: "Use space overrides", detailKey: "If set to true, skip all actual space operations and use the overrides"),
        // Battery & Power
        KeyCatalogEntry(key: "SUBatteryInfoOverridePluggedIn", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Battery info override plugged in", detailKey: "If set to true, battery will be considered as plugged-in. If false, battery will be considered as not plugged in. This overrides SUIgnoreBatteryInfo", kind: .integer),
        KeyCatalogEntry(key: "SUBatteryInfoOverrideWirelessCharging", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Battery info override wireless charging", detailKey: "If set to true, battery will be considered as wirelessly charging. If false, battery will be considered as wirelessly charging. This overrides SUIgnoreBatteryInfo", kind: .integer),
        KeyCatalogEntry(key: "SUBatteryLevelOverride", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Battery level override", detailKey: "Set this to a numerical value from 0 to 100 to override the current battery level. This overrides SUIgnoreBatteryInfo", kind: .integer),
        KeyCatalogEntry(key: "SUCustomerPowerPolicies", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Customer power policies", detailKey: "If set to true, customer power policies will be used on internal build"),
        KeyCatalogEntry(key: "SUDisableUserWiFiOnlyPeriod", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Disable user Wi-Fi only period", detailKey: "Disables wifi-only download period, allowing cellular download immediately"),
        KeyCatalogEntry(key: "SUIgnoreBatteryInfo", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Ignore battery info", detailKey: "If set to true, battery will be considered as plugged-in and fully charged"),
        KeyCatalogEntry(key: "SUNetworkMonitorOverride", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Network monitor override", detailKey: "Set this to override the network monitor.", kind: .integer),
        KeyCatalogEntry(key: "SUOverrideAllowAutoDownloadOnBattery", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Override allow auto download on battery", detailKey: "If set to true, allow auto-downloading on battery"),
        KeyCatalogEntry(key: "SUOverrideAutoDownloadOnBatteryDelay", domain: .softwareUpdateServices, group: "Battery & Power", titleKey: "Override auto download on battery delay", detailKey: "Delay before auto-downloading on battery after the update is fully-unramped", kind: .integer),
        // SSO & Personalization
        KeyCatalogEntry(key: "SUSSOTokenForPersonalization", domain: .softwareUpdateServices, group: "SSO & Personalization", titleKey: "SSO token for personalization", detailKey: "If set, use this token for personalization", kind: .text),
        KeyCatalogEntry(key: "SUSSOUsernameForPersonalization", domain: .softwareUpdateServices, group: "SSO & Personalization", titleKey: "SSO username for personalization", detailKey: "If set, use this username for personalization", kind: .text),
        KeyCatalogEntry(key: "SUSuppressSSOTokenInDownload", domain: .softwareUpdateServices, group: "SSO & Personalization", titleKey: "Suppress SSO token in download", detailKey: "If set to true, suppress issuing apple connect SSO token when downloading SU asset."),
        KeyCatalogEntry(key: "SUSuppressSSOTokenInInstall", domain: .softwareUpdateServices, group: "SSO & Personalization", titleKey: "Suppress SSO token in install", detailKey: "If set to true, suppress issuing apple connect SSO token when installing SU."),
        // Advanced & Testing
        KeyCatalogEntry(key: "SUAnalyticsSubmissionInterval", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Analytics submission interval", detailKey: "Sets the time interval(in minutes) for the submission of Analytics events", kind: .integer),
        KeyCatalogEntry(key: "SUBypassSystemRootWarning", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Bypass system root warning", detailKey: "If set to true, updates won't be blocked on live fs"),
        KeyCatalogEntry(key: "SUDisableFollowUps", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Disable follow ups", detailKey: "If set to true, don't post followups"),
        KeyCatalogEntry(key: "SUEnablePreSuStaging", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Enable pre SU staging", detailKey: "If set to true, enable pre SU staging in SUCore"),
        KeyCatalogEntry(key: "SUEnablePreSuStagingForOptionalAssets", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Enable pre SU staging for optional assets", detailKey: "If set to true, enable pre SU staging for optional assets in SUCore"),
        KeyCatalogEntry(key: "SUEnableRapidReturnToService", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Enable rapid return to service", detailKey: "Enable Rapid Return to Service for testing"),
        KeyCatalogEntry(key: "SUFakeInstallFailure", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Fake install failure", detailKey: "If set to true, force an installation failure"),
        KeyCatalogEntry(key: "SUKeybagState", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Keybag state", detailKey: "Set this to override the keybag state.", kind: .integer),
        KeyCatalogEntry(key: "SUOverrideCarrierDownloadPolicyProperties", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Override carrier download policy properties", detailKey: "Override carrier download policy properties. Don't set via sus_tool; use defaults write instead", kind: .text),
        KeyCatalogEntry(key: "SUOverrideDocumentationPath", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Override documentation path", detailKey: "Path to override the documentation (presented in the pane)", kind: .text),
        KeyCatalogEntry(key: "SUOverrideGranularRamping", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Override granular ramping", detailKey: "If set to true, descriptors will be considered granularly ramped"),
        KeyCatalogEntry(key: "SUOverrideRamping", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Override ramping", detailKey: "If set to true, descriptors will be considered ramped"),
        KeyCatalogEntry(key: "SUOverrideSessionIDRampingPortion", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Override session ID ramping portion", detailKey: "To override the ramping portion of the session id", kind: .text),
        KeyCatalogEntry(key: "SURecommendedUpdateInterval", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Recommended update interval", detailKey: "Interval time in seconds between recommended update notifications", kind: .integer),
        KeyCatalogEntry(key: "SUTestGetOffSampleRate", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Test get off sample rate", detailKey: "The sample rate (probability) of enabling the Get-Off testing flow", kind: .integer),
        KeyCatalogEntry(key: "SUUnmetConstraints", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Unmet constraints", detailKey: "Simulates unmet installation constraints", kind: .integer),
        KeyCatalogEntry(key: "SUUseXPCActivityScheduler", domain: .softwareUpdateServices, group: "Advanced & Testing", titleKey: "Use XPC activity scheduler", detailKey: "If set to true, the SUCoreXPCActivity scheduler will be used for scheduling"),
        KeyCatalogEntry(key: "SUScanResultsCachingDuration", domain: .softwareUpdateSettings, group: "Advanced & Testing", titleKey: "Scan results caching duration", detailKey: "How long, in minutes, to cache discovered scan results when the platform supports it.", kind: .integer),
        KeyCatalogEntry(key: "SUKeepPreviousMockingKitSesson", domain: .softwareUpdateSettings, group: "Advanced & Testing", titleKey: "Keep previous Mocking Kit session", detailKey: "Keeps Mocking Kit test-plan sessions alive after test execution. Internal test infrastructure; usually a no-op on a retail device."),
        KeyCatalogEntry(key: "SUSkipMockingKitPIDValidation", domain: .softwareUpdateSettings, group: "Advanced & Testing", titleKey: "Skip Mocking Kit PID validation", detailKey: "Bypasses the Process ID validation for Mocking Kit test-plan sessions. Internal test infrastructure."),
        KeyCatalogEntry(key: "SURecoveryOSProfileStatus", domain: .softwareUpdateSettings, group: "Advanced & Testing", titleKey: "RecoveryOS profile installed", detailKey: "Marks the RecoveryOS (NeRD) profile as installed for Constellation status display criteria."),
        // Coming Soon Tip
        KeyCatalogEntry(key: "SUShowComingSoonTip", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Force show Coming Soon tip", detailKey: "Forcibly shows the Software Update Coming Soon tip regardless of its actual status."),
        KeyCatalogEntry(key: "SUHideComingSoonTip", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Force hide Coming Soon tip", detailKey: "Forcibly hides the Software Update Coming Soon tip regardless of its display criteria."),
        KeyCatalogEntry(key: "SUComingSoonTipTitle", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Coming Soon tip title", detailKey: "Overrides the title shown in the Coming Soon tip.", kind: .text),
        KeyCatalogEntry(key: "SUComingSoonTipMessage", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Coming Soon tip message", detailKey: "Overrides the message body shown in the Coming Soon tip.", kind: .text),
        KeyCatalogEntry(key: "SUComingSoonTipImageSystemName", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Coming Soon tip SF Symbol", detailKey: "Overrides the SF Symbol image name shown in the Coming Soon tip (for example: sparkles).", kind: .text),
        KeyCatalogEntry(key: "SUComingSoonTipLearnMoreLink", domain: .softwareUpdateSettings, group: "Coming Soon Tip", titleKey: "Coming Soon tip Learn More link", detailKey: "Overrides the URL opened by the tip Learn More link.", kind: .text),
        // Update UI State
        KeyCatalogEntry(key: "needsAlertPresentationAfterOTAUpdate", domain: .softwareUpdateServicesUIiOS, group: "Update UI State", titleKey: "Needs alert after OTA update", detailKey: "Marks that the post-OTA update-complete alert should be presented. State flag."),
        KeyCatalogEntry(key: "lastOSVersion", domain: .softwareUpdateServicesUIiOS, group: "Update UI State", titleKey: "Last OS version", detailKey: "The last OS version recorded by the Software Update UI. State value.", kind: .text),
        KeyCatalogEntry(key: "softwareUpdateState", domain: .softwareUpdateServicesUIiOS, group: "Update UI State", titleKey: "Software update state", detailKey: "Overrides the Software Update UI state value. Experimental; may show an inaccurate state.", kind: .integer),
    ]
}

