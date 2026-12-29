// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// 远程资源中心：上半部是 Live 资源区（检查、下载、应用已验证
/// 的小更新，真实接入界面与资源库）。下半部的经典资源包
/// （OTAResourceEngine 的 15 类）经第二轮审计 C2-P2-2 核实
/// 下游零消费：同步管道真实，但没有任何功能模块读取同步
/// 结果，在这里更新不会改变应用行为。因此经典资源包的
/// 刷新/更新/回滚入口已下线，只留「暂未开放」说明；引擎与
/// 已同步数据保留，接上消费方后可恢复入口。
struct OTAResourceCenterView: View {
    var body: some View {
        List {
            LiveSections()
            legacyResourcesNoteSection
        }
        .navigationTitle(L("远程资源中心"))
    }

    // MARK: - 经典资源包（暂未开放）

    private var legacyResourcesNoteSection: some View {
        let header: String = LilaCopy.localized("资源包", "Resource Packs")
        let note: String = LilaCopy.localized(
            "网络规则、DNS 模板、广告过滤规则等资源包暂未开放：它们尚未接入对应功能模块，在这里更新不会改变应用行为。接入完成后会在此处开放更新。",
            "Resource packs such as network rules, DNS templates and ad-blocking rules are not open yet: they are not wired into any feature module, so updating them here would not change app behaviour. Updating opens here once they are wired in.")
        return Section {
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
        } header: {
            Text(header)
        }
    }
}
