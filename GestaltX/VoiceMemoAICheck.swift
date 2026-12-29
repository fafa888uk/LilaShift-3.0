// SPDX-License-Identifier: GPL-3.0-only
//
//  VoiceMemoAICheck.swift
//  Line I1 / 2-43: voice-memo AI model health check — completes
//  the model-probe half that the export page was missing.
//
//  Follows Erosion-CN v1.0.19's VoiceMemosAIView (Kianuni,
//  GPL-3.0): beside the recording export, the page reports the
//  on-device models the memo features depend on — transcription
//  and translation caches, media-analysis assets — plus the
//  iOS 27 advanced-AI slot state read live. The probe data is
//  LilaShift's own ModelCacheProbe and LiveGestaltProbe; every
//  row reports what was actually measured (accessible / files /
//  bytes), and an unreadable target is shown as not accessible,
//  never as healthy. See Licenses/ThirdPartyNotices.txt.

import Foundation
import SwiftUI

enum VoiceMemoAICheck {
    struct Row: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let detail: String
        let healthy: Bool?
    }

    static func run() -> [Row] {
        var rows: [Row] = []
        let items = ModelCacheProbe.probe()
        for item in items {
            rows.append(Row(
                id: item.id, title: item.title,
                detail: item.accessible
                    ? String(format: L("%d cached files, %@"),
                             item.fileCount, ModelCacheProbe.formatBytes(item.totalBytes))
                    : item.statusNote,
                healthy: item.accessible ? (item.fileCount > 0) : false))
        }
        // iOS 27 advanced-AI experiment slots, read live: the
        // personal translator capability is the slot the memo
        // translation path depends on.
        let translator = LiveGestaltProbe.queryBool(
            GestaltBootSafetyPolicy.CapabilityKey.personalTranslator)
        rows.append(Row(
            id: "slot.personalTranslator",
            title: L("Personal translator capability (live)"),
            detail: translator.map { $0 ? L("Enabled") : L("Not enabled") }
                ?? L("The live value could not be read."),
            healthy: translator))
        let audio = LiveGestaltProbe.queryBool(
            GestaltBootSafetyPolicy.CapabilityKey.audioIntelligence)
        rows.append(Row(
            id: "slot.audioIntelligence",
            title: L("Audio intelligence capability (live)"),
            detail: audio.map { $0 ? L("Enabled") : L("Not enabled") }
                ?? L("The live value could not be read."),
            healthy: audio))
        return rows
    }
}

/// The check's UI: a section the export page links to, so the
/// export and the model health live on one route.
struct VoiceMemoAICheckView: View {
    @State private var rows: [VoiceMemoAICheck.Row] = []

    var body: some View {
        List {
            Section {
                Text(L("Checks the on-device models that voice-memo transcription, translation and media analysis depend on, and reads the related capability slots live. An inaccessible target is shown as such — it is never reported as healthy."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Run model check")) { rows = VoiceMemoAICheck.run() }
            } header: {
                Text(L("Voice Memo AI Model Check"))
            }
            ForEach(rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.subheadline)
                        Text(row.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(row.healthy.map { $0 ? L("OK") : L("Check needed") } ?? L("Unknown"))
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .navigationTitle(L("Voice Memo AI Model Check"))
        .task { rows = VoiceMemoAICheck.run() }
    }
}
