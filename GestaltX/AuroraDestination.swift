// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// Historical catalog identifiers still resolve to the same Aurora leaves.
// A catalog item resolves to its own leaf unless explicitly aliased.
enum AuroraDiagnosticPage: String, Equatable {
    case lilaIntelligence
    case healthScore
    case dependencyAnalyzer
    case faultDiagnosis
    case diagnosticsExpansion
    case deviceDiagnostics
    case structuredLog
    case networkProbe
    case accessProbe
    case reportLens
    case faultTranslator
    case egressProbe
}

enum AuroraDocumentPageID: String, Equatable {
    case safePatch
    case deviceFingerprint
    case acceptance
    case restoreIntelligence
    case modifiedValues
    case personalization
    case launchArtwork
    case fileBrowser
    // Line F2: the data-driven preference-key batch catalog, and
    // its Settings & Phone preset-filter entry.
    case keyCatalog
    case keyCatalogSettingsPhone
    case backups
}

enum AuroraOfficialPage: String, Equatable {
    case brightnessWrite
    case intelligenceReport
    case resourceMonitor
    case liveCharts
    case networkCheck
    case plistWorkspace
    case sessionLog
    case walletCardSkin
    case passcodeTheme
    case pairingFile
    case devicePairingGuide
    case notificationSoundCaptureGuide
    // Facet optional module (hotd0g): status bar, custom icons,
    // app badges, wallet card face, and their unified backups.
    case facetStatusBar
    case facetIconTheme
    case facetBadges
    case facetWalletCard
    case facetRespring
    case facetBackups
    // One-click restore (60000007): aggregate executor over the
    // device-parameter original backup and every Facet store's
    // recorded originals.
    case oneClickRestore
    // App Liquid Glass (hotd0g): WeChat first, extensible catalog.
    case appGlass
    case liquidGlassCustom
    case wechatLab
    case batteryPower
    case wallpaperCatalog
    // Fun Tools (2026-12-19): nine Home 新功能 tools.
    case funRingtone
    case funContainers
    case funCacheClean
    case funCameraPro
    case funMetalHUD
    case funClockFreeze
    case funDataMigration
    case funDuplicates
    case funWiFiShare
    case funCallTone
    case funSpringBoard
    case funHomeLayout
    case funFontInstaller
    // Bark push sender (Finb/Bark protocol, MIT).
    case barkPush
    case systemOverwrite
    // Duo full-screen adaptation (hotd0g): per-app SDK tag.
    case duoAdaptation
    // Standalone 5G (hotd0g): per-slot carrier bundle rebinding.
    case carrier5G
    case globalRefresh
    case systemTweaks
    case signingHealth
    case autoRestore
    case healthCenter
    case systemAdjust
    // Samae beautification increment: dialer keypad theme
    // (existing DialerSkin page, now Aurora-registered),
    // whole-desktop presets, online icon-theme sources. The
    // passcode keypad theme above gained its real write path.
    case dialerTheme
    case homePreset
    case iconThemeRepo
    case pluginInject
    case appSourceStore
    case shortcutsActions
    // CarPlay wallpaper cache replacement (hotd0g).
    case carPlayWallpaper
    // Splash-ad cache lock (Erosion-CN port, 58000061): the
    // write half of the W6 splash-ad path table — lock/restore
    // with read-back verification, sentinel-gated.
    case adLock
    // Experimental kernel channel lab: session-based kernel
    // read/write on iOS 27.0–27.2.1 (the window is the gate;
    // recorded pairs are measured, unrecorded pairs open
    // labelled untested), off by default, risk-gated.
    // See KernelChannel/.
    case kernelLab
    // Guided eSIM card-writing wizard for the China-mainland
    // iPhone 18 Pro Max (A3718), 58000061: self-check first,
    // then the six settled steps over the real write paths.
    case esimWizard
    // Custom rendering resolution (experimental, clean-room):
    // canvas_width / canvas_height in the IOMobileGraphicsFamily
    // preferences, with backup, native-band guard and a
    // post-apply confirmation watchdog.
    case customResolution
    // Sideload update tracking: GitHub release watching with an
    // honest recorded-installed-version model.
    case sideloadUpdates
    // Probe mode (checklist items 19-22): scan / flip / experimental
    // guessed writes over other apps' config files.
    case probeMode
    // System wallpaper store (PosterBoard): .tendies packs and
    // generated video wallpapers into PRBPosterExtensionDataStore
    // 61 descriptors, single active collections provider only.
    case posterBoard
    // Control Center layout editor (line H, S-22): reorder
    // controls, presets, legacy module switches over the two
    // ControlCenter plists, snapshot-first writes.
    case controlCenterLayout
    // Installed-wallpaper gallery (line H, S-35): browse every
    // PosterBoard descriptor with snapshot / original previews.
    case installedWallpapers
    // R2 tools line (checklist 179/180/184/187).
    case profilesTool
    case otaBlock
    case screenTime
    case airDrop
    // Watch cross-version pairing (NanoRegistry bounds):
    // pair a newer-watchOS or retired Watch without changing
    // iOS; per-key snapshot restore on the shared PlistStore.
    case watchPairing
    case uiKitKeys
    case systemApps
    case xInAppGlass
    case homeOrganizer
    case appSounds
    case siriAISpoof
    // watchGestalt is intentionally absent: no watch-side helper
    // exists and the offset table was never loaded, so the page
    // shipped as an unusable catalog. The WatchGestalt sources
    // stay in the tree; restore this case (plus the host case,
    // catalog entry and directory position) only when the
    // feature can actually be used.
    // Stage Manager / iPadOS mode （多任务小窗）: dedicated page
    // hosting the single stageManager capability, pinned to
    // Home's Common section.
    case stageManager
}

enum AuroraCreativePage: String, Equatable {
    case wallpaperStudio
    case camloMorph
    case camloParallax
    case camloCutout
    case camloParticles
    case camloVideo
    case camloDayNight
    case camloPreview
    case camloInstalled
    case camloXray
}

enum AuroraDestination: Equatable {
    case dashboard(DashboardV3Destination)
    case diagnostic(AuroraDiagnosticPage)
    case document(AuroraDocumentPageID)
    case official(AuroraOfficialPage)
    case creative(AuroraCreativePage)
    case fields, about, networkHub, softwareUpdate, settings, ipaAudit, dvt, signing, beautify, cloudBackup, modelSpoof

    static func resolve(_ id: String) -> Self? {
        let id = LilaFeatureRegistry.canonicalID(id)
        switch id {
        case "home.signing": return .signing
        case "classic.fields": return .fields
        case "classic.about": return .about
        case "extra.networkHub": return .networkHub
        case "extra.cloudBackup": return .cloudBackup
        case "extra.modelSpoof": return .modelSpoof
        case "extra.otaUpdateCenter": return .softwareUpdate
        case "page.appearance": return .settings
        case "page.ipaAudit": return .ipaAudit
        case "page.dvtLocation": return .dvt
        case "page.beautify": return .beautify
        default: break
        }
        if id.hasPrefix("dash."), let dashboard = DashboardV3Destination(rawValue: String(id.dropFirst(5))) {
            return .dashboard(dashboard)
        }
        guard id.hasPrefix("page.") else { return nil }
        let key = String(id.dropFirst(5))
        if let page = AuroraDiagnosticPage(rawValue: key) { return .diagnostic(page) }
        if let page = AuroraDocumentPageID(rawValue: key) { return .document(page) }
        if let page = AuroraOfficialPage(rawValue: key) { return .official(page) }
        if let page = AuroraCreativePage(rawValue: key) { return .creative(page) }
        return nil
    }

    var identifier: String {
        switch self {
        case .dashboard(let page): "overview.\(page.rawValue)"
        case .diagnostic(let page): "diagnostic.\(page.rawValue)"
        case .document(let page): "document.\(page.rawValue)"
        case .official(let page): "official.\(page.rawValue)"
        case .creative(let page): "creative.\(page.rawValue)"
        case .fields: "document.fields"
        case .about: "about"
        case .networkHub: "networkHub"
        case .softwareUpdate: "softwareUpdate"
        case .settings: "settings"
        case .ipaAudit: "ipaAudit"
        case .dvt: "dvt"
        case .signing: "signing"
        case .beautify: "beautify"
        case .cloudBackup: "cloudBackup"
        case .modelSpoof: "modelSpoof"
        }
    }
}

extension LilaFeature {
    var auroraDestination: AuroraDestination? { AuroraDestination.resolve(id) }
}

/// Both navigation hosts consume the same route. This resolver only
/// recognizes the app's own network-inbox URL; the URL itself grants no
/// authorization and carries no subscription, nodes, or credentials.
enum ExternalNetworkRoute {
    static let featureID = "extra.networkHub"

    static func recognizesShareURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return components.scheme?.lowercased() == SharedAppGroups.hostURLScheme.lowercased()
            && components.host?.lowercased() == "network-share"
            && components.percentEncodedPath.isEmpty && components.query == nil && components.fragment == nil
            && components.user == nil && components.password == nil && components.port == nil
    }

    static func recognizesShortcut(_ request: String) -> Bool {
        UUID(uuidString: request) != nil
    }
}
