// SPDX-License-Identifier: GPL-3.0-only
// W7 AppleLens registration (LilaShift 5.0.0, Wave 2) — the
// directory metadata for the three AppleLens iOS-subset tools.
//
// This file ONLY declares metadata. It does not modify
// `FeatureCatalog`, `ContentView` or any other wiring: the
// coordinator merges these three items into the catalog and the
// diagnostics page. Until that wiring lands, the items live here
// and are covered by `W7AppleLensTests`.
//
// Every item points at the same SwiftUI view,
// `W7AppleLensCard`, and names the section inside it, so the
// coordinator can deep-link to one tool without a second view
// per item. This mirrors `W5Registration.swift`.
//
// Not a fourth item: the merged `W7IntelligenceReport` (the
// offline Apple Intelligence report counter, page
// `page.intelligenceReport`) is a different feature that already
// exists. Nothing here duplicates it.
import Foundation

/// The W7 AppleLens iOS-subset directory: transparent report
/// decoding, the structured fault translator, and the egress /
/// QUIC / TLS probe — all in the Diagnostics category, all shown
/// by `W7AppleLensCard`.
enum W7AppleLensRegistration {
    /// One directory entry: the stable id, the Chinese title shown
    /// in the catalog, the English title, the catalog category, the
    /// SwiftUI view type that renders it, and the section inside
    /// that view.
    struct Item: Equatable, Sendable {
        let id: String
        let chineseTitle: String
        let englishTitle: String
        let category: FeatureCatalogCategory
        let viewType: String
        let section: String
        let description: String
    }

    /// The single SwiftUI view type for all three items.
    static let viewType = "W7AppleLensCard"

    /// The three items, in audit order (ReportLens first — the
    /// most valuable portable part — then the translator, then
    /// the probe).
    static let items: [Item] = [
        Item(
            id: "w7.reportLens",
            chineseTitle: ArText.d("透明报告解码"),
            englishTitle: "Transparent Report Decoder",
            category: .deviceDiagnostics,
            viewType: viewType,
            section: "report",
            description: "Decodes an imported Apple Intelligence Report JSON or .ips diagnostic report into readable counts and summaries. Read-only; nothing is uploaded or retained."),
        Item(
            id: "w7.faultTranslator",
            chineseTitle: ArText.d("故障翻译器"),
            englishTitle: "Fault Translator",
            category: .deviceDiagnostics,
            viewType: viewType,
            section: "translator",
            description: "Translates pasted system-log text against eight known fault patterns into structured explanations, including UAF model-download progress."),
        Item(
            id: "w7.egressProbe",
            chineseTitle: ArText.d("出口与 QUIC / TLS 探针"),
            englishTitle: "Egress, QUIC and TLS Probe",
            category: .deviceDiagnostics,
            viewType: viewType,
            section: "probe",
            description: "Measures the network egress, UDP 443 QUIC handshakes and the TLS certificate chains of nine Apple and relay endpoints. Read-only; does not read system proxy settings."),
    ]

    /// Every item id, for validating stored orders and for the
    /// coordinator's merge (an id already in the catalog is a
    /// conflict, never a silent duplicate).
    static var allIDs: Set<String> { Set(items.map(\.id)) }
}
