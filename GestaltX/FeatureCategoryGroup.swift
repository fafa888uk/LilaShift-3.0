// SPDX-License-Identifier: GPL-3.0-only
// Feature category groups (LilaShift 5.1.2 stages 3–5, task book
// §4.2) — the seven first-level groups the home and the catalog
// browser are organized by.
//
// A group is a presentation layer over the eleven
// `FeatureCatalogCategory` values, not a replacement: every catalog
// item belongs to exactly one group, and the old categories stay as
// the sub-grouping (the catalog browser's category filter, the
// `byCategory` sort and the category tests are unchanged, so no
// stored setting moves). Group G holds no catalog items: its
// entries are the help surfaces, listed from `HelpEntry.all`.
//
// Mapping (task book §4.2, per item — the counts are asserted in
// FeatureCategoryGroupTests, so a catalog change fails loudly
// instead of silently landing an item in the wrong group):
//   A smartEnhancement (14): the unlock / AI / eSIM old categories
//     plus the device-capability fingerprint page.
//   B locationDevice (3): DVT, the device-pairing guide and the
//     model-number entry (device identification). No Reloc: the
//     MFi route retired in stage 2 and must never reappear here.
//   C systemManagement (22): system-settings and advanced presets,
//     the modified-values page and the personalization page
//     (custom presets live here, per §4.2 C), plus standalone region
//     and wireless settings.
//   D personalization (27): screen-lock and launch-artwork pages
//     and presets, plus the wallet card skin.
//   E diagnosticsMonitoring (19): the diagnostics pages except the
//     fingerprint (A), the IPA audit (F) and the pairing guide (B),
//     plus the session log and the notification-capture guide.
//   F dataSecurity (6): backups, the IPA audit, the file browser,
//     the local plist workspace and the pairing file.
//   G aboutHelp (0 catalog items): tutorial, compatibility, FAQ,
//     open source, licenses, update channel and feedback.
import Foundation

/// The seven first-level feature groups (task book §4.2), in
/// display order. `title` reuses existing localized strings
/// wherever one already says the same thing, so only the genuinely
/// new group names added localization keys.
enum FeatureCategoryGroup: String, CaseIterable, Identifiable, Sendable {
    case smartEnhancement
    case locationDevice
    case systemManagement
    case personalization
    case diagnosticsMonitoring
    case dataSecurity
    case aboutHelp

    var id: String { rawValue }

    /// The task-book letter (A–G), shown on the group chip.
    var letter: String {
        switch self {
        case .smartEnhancement: return "A"
        case .locationDevice: return "B"
        case .systemManagement: return "C"
        case .personalization: return "D"
        case .diagnosticsMonitoring: return "E"
        case .dataSecurity: return "F"
        case .aboutHelp: return "G"
        }
    }

    var title: String {
        switch self {
        case .smartEnhancement: return L("Smart Enhancements")
        case .locationDevice: return L("Location & Device")
        case .systemManagement: return L("System Management")
        case .personalization: return L("Personalization")
        case .diagnosticsMonitoring: return L("Diagnostics & Monitoring")
        case .dataSecurity: return L("Data & Security")
        case .aboutHelp: return L("About & Help")
        }
    }

    var symbol: String {
        switch self {
        case .smartEnhancement: return "sparkles"
        case .locationDevice: return "mappin.circle"
        case .systemManagement: return "gearshape"
        case .personalization: return "paintpalette"
        case .diagnosticsMonitoring: return "stethoscope"
        case .dataSecurity: return "shield.checkered"
        case .aboutHelp: return "questionmark.circle"
        }
    }

    /// The catalog items in this group, in catalog order. Group G
    /// has none: its entries come from `HelpEntry.all`.
    func items() -> [FeatureCatalogItem] {
        FeatureCatalog.allItems.filter { Self.group(for: $0) == self }
    }

    /// The group of one catalog item. Per-id overrides first (the
    /// pages whose task-book home differs from their old category),
    /// then the old category. The switch over the old categories
    /// is exhaustive, so a category added later fails the build
    /// here instead of silently dropping its items.
    static func group(for item: FeatureCatalogItem) -> FeatureCategoryGroup {
        switch item.id {
        case "page.deviceFingerprint":
            // §4.2 A lists device-capability detection.
            return .smartEnhancement
        case "page.dvtLocation", "page.devicePairingGuide", "modelNumber":
            // §4.2 B: DVT, device pairing, device identification.
            // No Reloc page exists any more (stage 2).
            return .locationDevice
        case "page.ipaAudit", "page.fileBrowser", "page.plistWorkspace", "page.pairingFile":
            // §4.2 F: IPA audit, file management, local data tools.
            return .dataSecurity
        case "page.personalization", "regionCode", "wapi":
            // Custom presets and standalone system settings belong in C.
            // The grouped eSIM & region shortcut remains in A.
            return .systemManagement
        case "page.sessionLog", "page.notificationSoundCaptureGuide":
            // §4.2 E: system log and diagnostic capture.
            return .diagnosticsMonitoring
        case "page.walletCardSkin":
            // §4.2 D: personalization.
            return .personalization
        default:
            break
        }
        switch item.category {
        case .smartUnlock, .appleIntelligence, .esimRegion:
            return .smartEnhancement
        case .systemSettings, .modifiedRecords, .advancedTools:
            return .systemManagement
        case .screenLock, .launchArtwork, .personalization:
            return .personalization
        case .deviceDiagnostics:
            return .diagnosticsMonitoring
        case .backupRestore:
            return .dataSecurity
        }
    }
}

// MARK: - Help entries (group G)

/// Where a group-G help entry leads, or `nil` when no in-app page
/// exists for it. A missing page is shown with the
/// "Not implemented" status instead of navigating somewhere
/// unrelated — a tutorial or FAQ page that does not exist is
/// shown as missing, never faked.
enum HelpEntryDestination: Sendable {
    /// The in-app compatibility page (`CompatibilityView`).
    case compatibility
    /// The About tab content, pushed on the current stack.
    case about
    /// The bundled GPL text (`LicenseTextView`).
    case license
    /// The Telegram updates channel (also the published contact
    /// for version notices and feedback).
    case updatesChannel
}

/// One help entry for group G (task book §4.2 G). The seven
/// entries are the task book's list, in the task book's order.
/// Entries with a destination navigate; entries without one show
/// the "Not implemented" status and do not navigate.
struct HelpEntry: Identifiable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let destination: HelpEntryDestination?

    /// The availability status of this entry: entries with a real
    /// destination are available, entries without one are not yet
    /// implemented. The status comes from the same seven states as
    /// the unified feature card, so the help list never claims a
    /// page exists that does not.
    var status: FeatureAvailabilityStatus {
        destination == nil ? .notImplemented : .available
    }

    static let all: [HelpEntry] = [
        HelpEntry(id: "help.tutorial", title: L("Tutorial"),
                  symbol: "book", destination: nil),
        HelpEntry(id: "help.compatibility", title: L("Compatibility"),
                  symbol: "iphone.badge.checkmark", destination: .compatibility),
        HelpEntry(id: "help.faq", title: L("FAQ"),
                  symbol: "questionmark.circle", destination: nil),
        HelpEntry(id: "help.openSource", title: L("Open Source & Acknowledgements"),
                  symbol: "books.vertical", destination: .about),
        HelpEntry(id: "help.licenses", title: L("Third-Party Licenses"),
                  symbol: "doc.text", destination: .license),
        HelpEntry(id: "help.updates", title: L("Telegram Updates Channel"),
                  symbol: "paperplane.fill", destination: .updatesChannel),
        HelpEntry(id: "help.feedback", title: L("Feedback"),
                  symbol: "envelope", destination: .updatesChannel),
    ]
}
