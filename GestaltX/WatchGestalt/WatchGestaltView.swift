// SPDX-License-Identifier: GPL-3.0-only
//
//  WatchGestaltView.swift
//  Checklist 237–259: the watch subsystem catalog page.
//
//  Honesty rules for this page: the watch-side helper app
//  target does not exist yet and the face-patch offset table is
//  not loaded, so every entry is shown disabled with its state
//  spelled out. Nothing here may look available before the
//  helper answers on a real watch, and every entry is
//  unverified on hardware.
//
//  DELISTED in 6.4.4: the page was removed from FeatureCatalog
//  and the tool directory — a catalog nothing on which can be
//  used does not ship as a reachable feature entry. The view,
//  catalog data, wire protocol and patch framework stay in the
//  source; re-list the page only when the helper exists and a
//  verified offset table is loaded.

import SwiftUI

struct WatchGestaltView: View {
    @State private var region: String = "LL"
    @State private var resolution: String = "S7–S9 45mm"

    private var helperReady: Bool {
        #if canImport(WatchConnectivity)
        return WatchGestaltTransport.shared.counterpartReachable
        #else
        return false
        #endif
    }

    var body: some View {
        List {
            Section {
                Label(LilaCopy.localized(
                    "手表端组件未就绪：手表端辅助程序尚未建立，所有条目仅作目录展示，不可写入。",
                    "The watch-side helper is not ready: the watch helper app has not been built yet, so every entry is shown for reference only and cannot be written."),
                      systemImage: "applewatch.slash")
                    .font(.footnote).foregroundStyle(.secondary)
                if !WatchCacheDataPatch.tableLoaded {
                    Label(WatchFacePatchError.offsetsNotLoaded.localizedDescription,
                          systemImage: "tablecells.badge.ellipsis")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            ForEach(WatchGestaltGroup.allCases.filter { $0 != .manual }) { group in
                Section {
                    ForEach(WatchGestaltCatalog.entries(in: group)) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.callout)
                                Text(entry.writes.isEmpty
                                     ? LilaCopy.localized("经缓存数据补丁写入（第 258 条）", "Written by the cache-data patch (entry 258)")
                                     : entry.writes.map(\.key).joined(separator: " · "))
                                    .font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Text(LilaCopy.localized("未验证", "Unverified"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .opacity(0.55)
                    }
                } header: {
                    Text(group.title)
                }
            }

            Section {
                Picker(LilaCopy.localized("手表地区", "Watch region"), selection: $region) {
                    ForEach(WatchRegionResolution.regions) { choice in
                        Text(LilaCopy.localized(choice.labelZH, choice.labelEN)).tag(choice.code)
                    }
                }
                .disabled(true)
                Picker(LilaCopy.localized("手表分辨率", "Watch resolution"), selection: $resolution) {
                    ForEach(WatchRegionResolution.resolutions) { choice in
                        Text("\(choice.label) · \(choice.width)×\(choice.height)").tag(choice.label)
                    }
                }
                .disabled(true)
                Text(LilaCopy.localized(
                    "地区与分辨率是手表侧的独立手动项（销售地区与地区代码分开选择），手表端组件就绪后开放。",
                    "Region and resolution are separate manual choices on the watch (sales region and region code are picked independently); they open once the watch-side helper is ready."))
                    .font(.caption2).foregroundStyle(.secondary)
            } header: {
                Text(WatchGestaltGroup.manual.title)
            }

            Section {
                Text(LilaCopy.localized(
                    "能力标记不会给手表增加缺失的传感器，也不会绕过健康权限。传感器类条目只亮开关不算通过，须以真实动作逐项验证。本页全部条目未经真机验证。",
                    "Capability flags do not add sensors the watch does not have and do not bypass health permissions. Sensor entries are not proven by a lit switch; each needs a real-action check. Nothing on this page is verified on hardware."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(LilaCopy.localized("Apple Watch 系统设置", "Apple Watch System Settings"))
    }
}
