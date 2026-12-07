// SPDX-License-Identifier: GPL-3.0-only
// W12 pairing & capture guides view (LilaShift 5.0.0; guides
// rewritten 55000020). Renders one W12Guide: intro, numbered
// steps, footer. Steps flagged needsExternalTool carry a
// "Needs another app" badge. The guides describe LilaShift's
// own flows: pairing starts on the DVT Virtual Location page
// and capture starts from the App Audio Library — this view
// is guidance only and starts neither itself.
import SwiftUI

struct W12PairingGuideView: View {
    let guide: W12Guide

    var body: some View {
        List {
            Section {
                Text(L(guide.introKey))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(guide.steps.indices, id: \.self) { index in
                    stepRow(index + 1, step: guide.steps[index])
                }
            } header: {
                Text(L("Steps"))
            }
            Section {
                Text(L(guide.footerKey))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L(guide.titleKey))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stepRow(_ number: Int, step: W12GuideStep) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(.caption.bold().monospacedDigit())
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.accentColor.opacity(0.15)))
                    .foregroundStyle(.tint)
                Text(L(step.titleKey))
                    .font(.headline)
            }
            Text(L(step.bodyKey))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if step.needsExternalTool {
                Label(L("Needs another app"), systemImage: "arrow.up.forward.app")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 4)
    }
}
