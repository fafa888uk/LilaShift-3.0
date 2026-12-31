// SPDX-License-Identifier: GPL-3.0-only
// Diagnostics section ids + detail pages.
//
// The full diagnostics cards live on secondary pages behind the
// More Tools diagnostics rows (AuroraAdvancedToolsView); the cards
// themselves are unchanged (the SwiftUI snapshot tests render them
// in isolation), only where they are hosted changed.
//
// The section ids are stable: they are the ordering keys stored in
// PersonalizationSettings (`homeSectionOrder`). The categories are
// fixed and semantically clear — each id names one diagnostic area,
// and the order is the enum's CaseIterable order unless the user
// reordered them in Preset Order & Cards.
import SwiftUI

/// One diagnostic area on the More Tools page. The raw value is the
/// stable id stored in PersonalizationSettings.
enum HomeDiagnosticsSectionID: String, CaseIterable, Identifiable, Sendable {
    case lilaIntelligence
    case safePatch
    case restore
    case healthScore
    case dependencyAnalyzer
    case deviceFingerprint
    case acceptance
    case faultDiagnosis
    case presetCatalog
    case personalization
    case diagnosticsExpansion
    // Wave 1 wiring (LilaShift 5.0.0): one row per Wave 1
    // diagnostics view. New cases go at the end so the stored
    // order keys of the existing sections never shift, and
    // `defaultOrder` (= `allCases`) picks them up automatically.
    case deviceDiagnostics
    case structuredLog
    case ipaAudit
    case networkProbe

    var id: String { rawValue }

    /// The default order of the sections on the home.
    static let defaultOrder: [HomeDiagnosticsSectionID] = allCases

    /// The editor, move buttons and rendered list must use the same order.
    /// Preserve the first occurrence, including hidden sections, and append
    /// sections introduced after this preference was saved.
    static func orderedSections(_ settings: PersonalizationSettings) -> [Self] {
        let known = settings.homeSectionOrder.compactMap { Self(rawValue: $0) }
        var seen = Set<Self>()
        return (known + defaultOrder).filter { seen.insert($0).inserted }
    }

    static func orderedVisibleSections(_ settings: PersonalizationSettings) -> [Self] {
        orderedSections(settings).filter { !settings.hiddenHomeSections.contains($0.rawValue) }
    }

    static func movedOrder(_ settings: PersonalizationSettings, moving section: Self, by offset: Int) -> [String]? {
        var order = orderedSections(settings)
        guard offset == -1 || offset == 1, let index = order.firstIndex(of: section),
              order.indices.contains(index + offset) else { return nil }
        order.swapAt(index, index + offset)
        return order.map(\.rawValue)
    }

    var title: String {
        switch self {
        case .lilaIntelligence: return L("Lila Intelligence")
        case .safePatch: return L("SafePatch Simulator")
        case .restore: return L("Restore Intelligence")
        case .healthScore: return L("System Health Score")
        case .dependencyAnalyzer: return L("Dependency Analyzer")
        case .deviceFingerprint: return L("Device Capability Fingerprint")
        case .acceptance: return L("Post-Modification Acceptance")
        case .faultDiagnosis: return L("Smart Fault Diagnosis")
        case .presetCatalog: return L("Preset Catalog")
        case .personalization: return LilaToolDirectory.presetPreferencesTitle
        case .diagnosticsExpansion: return L("Diagnostics Expansion")
        case .deviceDiagnostics: return L("Device Diagnostics")
        case .structuredLog: return L("Structured Log")
        case .ipaAudit: return L("IPA Security Audit")
        case .networkProbe: return L("Network Diagnostics")
        }
    }

    var subtitle: String {
        switch self {
        case .lilaIntelligence:
            return L("Personalized recommendations for this device, generated locally from real readings.")
        case .safePatch:
            return L("See what a change would do before you enable it. Simulation only — nothing is written.")
        case .restore:
            return L("Modification timeline and precise restore, from trusted records only.")
        case .healthScore:
            return L("Cache, compatibility, backup and modification risk, from real readings only.")
        case .dependencyAnalyzer:
            return L("Dependencies, conflicts and duplicates for a proposal, before you stage it.")
        case .deviceFingerprint:
            return L("This device's real capabilities and build, recorded locally with a SHA-256 digest.")
        case .acceptance:
            return L("Re-read the device after a restart and check what actually stuck.")
        case .faultDiagnosis:
            return L("What went wrong, why, and what to try — from real readings only.")
        case .presetCatalog:
            return L("Search, filter and save presets — from the catalog only.")
        case .personalization:
            return L("Custom presets, catalog sort and Tools page cards — saved on this device only.")
        case .diagnosticsExpansion:
            return L("Battery, app cache, connection status and the operation log — read-only.")
        case .deviceDiagnostics:
            return L("Screen, biometrics, Low Power Mode, brightness and disk space — read-only, from public iOS APIs.")
        case .structuredLog:
            return L("This app's own operation events and session log, with level and keyword filters; sharing exports the entries shown.")
        case .ipaAudit:
            return L("Audit an IPA file on this device: Mach-O and signature parsing, threat verdicts and CVE radar. Read-only — never installed or executed.")
        case .networkProbe:
            return L("Ping, traceroute and egress ASN — real measurements only.")
        }
    }

    var symbol: String {
        switch self {
        case .lilaIntelligence: return "brain"
        case .safePatch: return "shield.checkered"
        case .restore: return "clock.arrow.circlepath"
        case .healthScore: return "heart.text.square"
        case .dependencyAnalyzer: return "point.3.connected.trianglepath.dotted"
        case .deviceFingerprint: return "cpu"
        case .acceptance: return "checkmark.seal"
        case .faultDiagnosis: return "stethoscope"
        case .presetCatalog: return "books.vertical"
        case .personalization: return "paintpalette"
        case .diagnosticsExpansion: return "waveform.path.ecg"
        case .deviceDiagnostics: return "iphone"
        case .structuredLog: return "text.alignleft"
        case .ipaAudit: return "shield"
        case .networkProbe: return "network"
        }
    }

    /// The full card for this area, hosted on its detail page.
    /// The card itself is unchanged; only where it is hosted moved.
    @MainActor
    @ViewBuilder
    var detailContent: some View {
        switch self {
        case .lilaIntelligence: LilaIntelligenceCard()
        case .safePatch: SafePatchCard()
        case .restore: RestoreIntelligenceCard()
        case .healthScore: SystemHealthScoreCard()
        case .dependencyAnalyzer: DependencyAnalyzerCard()
        case .deviceFingerprint: DeviceFingerprintCard()
        case .acceptance: PostModificationAcceptanceCard()
        case .faultDiagnosis: SmartFaultDiagnosisCard()
        case .presetCatalog: PresetCatalogCard()
        case .personalization: PersonalizationCenterCard()
        case .diagnosticsExpansion: DiagnosticsExpansionCard()
        case .deviceDiagnostics: DeviceDiagnosticsCard()
        // StructuredLogView reads its GestaltManager from the
        // environment, exactly like the other cards here
        // (LilaIntelligenceCard, DependencyAnalyzerCard): the
        // detail page is hosted inside ContentView, which injects
        // `.environmentObject(model)`, so no model is passed.
        case .structuredLog: StructuredLogView()
        case .ipaAudit: IPAAuditView()
        case .networkProbe: NetworkProbeCard()
        }
    }
}

/// A secondary page hosting one full diagnostics card. The card
/// itself is unchanged; it reads the same GestaltManager and the
/// same shared diagnostics cache as it did on the home. Hosted by
/// the More Tools diagnostics rows, whose order and visibility
/// come from PersonalizationSettings.
struct HomeDiagnosticsDetailPage: View {
    let section: HomeDiagnosticsSectionID

    var body: some View {
        content
            .background(GlassBackground())
            .navigationTitle(section.title)
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        if section == .ipaAudit {
            // 5.1.3 real-device fix: IPAAuditView's root is a List,
            // which is itself a scroll container. Hosting it inside
            // the ScrollView below collapsed the List to zero height
            // and the page rendered blank on device (5.1.2). A
            // self-scrolling detail view must be hosted directly,
            // never nested inside another ScrollView.
            section.detailContent
        } else {
            ScrollView {
                section.detailContent
                    .padding()
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
}
