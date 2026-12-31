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
                Text(guide.id == "pairing"
                     ? LilaCopy.localized("在紫序中启动配对，在设置中确认。记录保存在本机钥匙串。Full 版提供内置回环，连接后再验证配对；Free 版没有隧道扩展。", "Start pairing in LilaShift, confirm in Settings and save the record in this device’s Keychain. Full includes built-in loopback; verify after connecting. Free has no tunnel extension.")
                     : L(guide.introKey))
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
        let builtIn = guide.id == "capture" && number == 2 && NetworkHubTunnelView.providerIsEmbedded
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(.caption.bold().monospacedDigit())
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.accentColor.opacity(0.15)))
                    .foregroundStyle(.tint)
                Text(builtIn ? LilaCopy.localized("检查紫序内置回环", "Check built-in loopback") : L(step.titleKey))
                    .font(.headline)
            }
            Text(builtIn ? LilaCopy.localized("在系统更新与配对中启动内置回环，再确认本机服务有响应。通道就绪不代表采集可用。", "Start built-in loopback under System Updates & Pairing and check the local response. This does not confirm capture support.") : L(step.bodyKey))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if step.needsExternalTool && !builtIn {
                Label(L("Needs another app"), systemImage: "arrow.up.forward.app")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 4)
    }
}
