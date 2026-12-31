// SPDX-License-Identifier: GPL-3.0-only
// LilaShift: a lightweight, task-oriented landing page.
// All device readings remain sourced from GestaltManager, never placeholders.
import SwiftUI

/// A navigation destination. `Hashable` so the catalog can
/// navigate by enum value (`NavigationLink(value:)` +
/// `.navigationDestination(for:)`): the destination view is
/// resolved by the NavigationStack, never by a closure passed
/// back into the view that builds the destination (see fix2 in
/// ContentView — a closure that called `dashboardDestination`
/// from inside `dashboardDestination` made its `some View`
/// return type refer to itself and the build failed).
///
/// The four one-tap family groups each have their OWN
/// destination (Stage 14): `.unlock` is the one-tap card only,
/// `.aiOnly` the AI-only card, `.siriAIMode` the Siri AI Mode
/// card, `.esimRegion` the eSIM & region card. Before Stage 14
/// all four opened `.unlock`, so every home tile led to the same
/// long page.
enum DashboardV3Destination: String, CaseIterable, Identifiable, Hashable {
    // Merge (LilaShift 5.0.0): .officialTools hosts the merged
    // official-API features (brightness write, intelligence report,
    // resource monitor, network egress check, wallpaper studio,
    // local plist workspace, session log, appearance mode). New
    // cases go at the end so stored destination orders never shift.
    // DVT port (5.1.0): .dvtLocation hosts the developer-
    // simulation page over the LocalDevVPN loopback (fixed pin
    // only in v1). Same end-of-list rule as above. It is the
    // only virtual-location destination: the former
    // .virtualLocation (Reloc MFi route) retired in 5.1.2
    // stage 2, so stored orders containing it resolve to
    // nothing — `resolvedOrder` ignores unknown raw values.
    case unlock, aiOnly, siriAIMode, esimRegion, diagnostics, restore, presets, advanced, officialTools, dvtLocation

    var id: String { rawValue }

    // Keep the descriptive directory name; use a shorter navigation heading
    // so a large native title need not truncate on the phone.
    var pageTitle: String {
        switch self {
        case .diagnostics: return L("Diagnostics")
        // Naming ruling: the page title carries both names —
        // Apple 智能 (国行强开).
        case .aiOnly: return LilaCopy.localized("Apple 智能（国行强开）", "Apple Intelligence (China Unlock)")
        default: return title
        }
    }

    var title: String {
        switch self {
        case .unlock: return L("One-Tap Unlock")
        case .aiOnly: return L("Apple Intelligence")
        case .siriAIMode: return L("Siri AI Mode")
        case .esimRegion: return L("China eSIM Unlock")
        case .diagnostics: return L("Advanced & Diagnostics")
        case .restore: return L("Restore")
        case .presets: return L("Feature Categories")
        case .advanced: return L("More Tools")
        case .officialTools: return L("Official API Tools")
        case .dvtLocation: return L("dvt.page.title")
        }
    }

    var subtitle: String {
        switch self {
        case .unlock: return L("Apple Intelligence & Region")
        case .aiOnly: return L("Check device compatibility and set up intelligent features with ease")
        case .siriAIMode: return L("Experimental")
        case .esimRegion: return L("Check device support and explore more ways to use eSIM")
        case .diagnostics: return L("Compatibility")
        case .restore: return L("Restore pre-unlock state")
        case .presets: return L("Personalization")
        case .advanced: return L("Explore more practical features")
        case .officialTools: return L("Brightness, reports, resource monitoring, wallpaper studio and local plist workspace — official APIs only.")
        case .dvtLocation: return L("dvt.page.subtitle")
        }
    }

    var symbol: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .aiOnly: return "sparkles"
        case .siriAIMode: return "waveform"
        case .esimRegion: return "simcard.fill"
        case .diagnostics: return "stethoscope"
        case .restore: return "clock.arrow.circlepath"
        case .presets: return "square.grid.2x2"
        case .advanced: return "slider.horizontal.3"
        case .officialTools: return "hammer"
        case .dvtLocation: return "mappin.circle"
        }
    }

    // Keep newly introduced sections visible when opening saved settings from
    // an older build; never trust stored values as arbitrary navigation routes.
    static func resolvedOrder(_ raw: String) -> [DashboardV3Destination] {
        let saved = raw.split(separator: ",").compactMap { DashboardV3Destination(rawValue: String($0)) }
        var unique: [DashboardV3Destination] = []
        for item in saved where !unique.contains(item) { unique.append(item) }
        for item in allCases where !unique.contains(item) { unique.append(item) }
        return unique
    }
}

/// The eight display sections of the redesigned home (LilaShift
/// 5.1.2 stage 3, task book §4.1), in display order. The sections
/// are a presentation layer: the destination-backed blocks inside
/// them still follow the user's destination order
/// (`HomeSectionID.resolvedSections`), so a stored order from an
/// older build keeps working and the Sort sheet keeps reordering
/// them. `destinations` is the static reachability model — the
/// destinations a section opens — used by the navigation tests to
/// prove every destination is still reachable from the home after
/// the redesign (the group tiles in Common Features cover the
/// unlock family; see DashboardV3NavigationTests).
enum DashboardHomeSection: String, CaseIterable, Identifiable, Sendable {
    case myDevice
    case deviceStatus
    case commonFeatures
    case smartEnhancement
    case diagnosticsSummary
    case recentActivity
    case pendingItems
    case allFeatures

    var id: String { rawValue }

    var title: String {
        switch self {
        case .myDevice: return L("My Device")
        case .deviceStatus: return L("Device Status")
        case .commonFeatures: return L("Common Features")
        case .smartEnhancement: return L("Smart Enhancements")
        case .diagnosticsSummary: return L("Diagnostics Summary")
        case .recentActivity: return L("Recent Activity")
        case .pendingItems: return L("Pending Items")
        case .allFeatures: return L("All Features")
        }
    }

    var subtitle: String? {
        switch self {
        case .myDevice, .deviceStatus, .recentActivity, .pendingItems:
            return nil
        case .commonFeatures:
            return L("Most-used presets at a glance.")
        case .smartEnhancement:
            return L("Set up eSIM, region code and Apple Intelligence in one tap.")
        case .diagnosticsSummary:
            return L("Health, simulation and recorded changes at a glance. Details are on the pages below.")
        case .allFeatures:
            return L("All tools")
        }
    }

    var symbol: String {
        switch self {
        case .myDevice: return "iphone"
        case .deviceStatus: return "checkmark.circle"
        case .commonFeatures: return "star.fill"
        case .smartEnhancement: return "sparkles"
        case .diagnosticsSummary: return "stethoscope"
        case .recentActivity: return "clock.arrow.circlepath"
        case .pendingItems: return "exclamationmark.circle"
        case .allFeatures: return "square.grid.2x2"
        }
    }

    /// The destinations this section opens directly. Sections
    /// without a destination open none: My Device and Device
    /// Status are summaries, Recent Activity tiles open whatever
    /// the user used last (dynamic, not static), and Pending
    /// Items rows open destinations already covered by the other
    /// sections.
    var destinations: [DashboardV3Destination] {
        switch self {
        case .myDevice, .deviceStatus, .commonFeatures,
             .recentActivity, .pendingItems:
            return []
        case .smartEnhancement:
            return [.unlock, .aiOnly]
        case .diagnosticsSummary:
            return [.diagnostics]
        case .allFeatures:
            return [.restore, .presets, .advanced, .officialTools, .dvtLocation]
        }
    }
}

enum DashboardV3HomeLayout {
    /// Allow space for both localized labels after the icon and chevron.
    static func tileColumnCount(viewportWidth: CGFloat, accessibility: Bool) -> Int {
        let contentWidth = viewportWidth - 2 * GlassTokens.pageMargin
        let minimumTileWidth: CGFloat = 200
        return !accessibility && contentWidth >= 2 * minimumTileWidth + GlassTokens.gridSpacing ? 2 : 1
    }
}
