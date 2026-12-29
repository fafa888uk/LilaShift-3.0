// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine
import SwiftUI

/// Signing-centre management pages (App ID quota, activation
/// set, per-app detail, data containers, pairing records).
/// Every number these pages show comes from a live query or
/// from the on-device records themselves; a value that cannot
/// be obtained is shown as unknown or as an error, never
/// filled in from an assumed constant.

// MARK: - App ID quota (live query only)

/// Pure presentation logic for the App ID quota view, kept
/// separate from the view so the wiring tests can pin it.
/// `freeLimit` is Apple's published free-team policy (10 App
/// IDs per 7 days); it is only ever used to label a computed
/// remainder as policy-based — the used count itself always
/// comes from the live `listAppIds` query result.
enum AppIDQuotaPresentation {
    static let freeLimit = 10

    /// Remaining slots, computed only for a free team and
    /// only from a real query result. Nil for paid teams,
    /// where Apple does not publish this weekly cap.
    static func remaining(used: Int, teamIsFree: Bool?) -> Int? {
        guard teamIsFree == true else { return nil }
        return max(0, freeLimit - used)
    }
}

struct AppIDQuotaView: View {
    @ObservedObject private var center = SigningCenter.shared

    var body: some View {
        Form {
            Section {
                if center.appIDQuotaLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(signCopy("正在向苹果查询已注册的 App ID…",
                                      "Querying Apple for registered App IDs…"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("signing-appid-quota-loading")
                } else if !center.appIDQuotaError.isEmpty {
                    Label(center.appIDQuotaError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red).textSelection(.enabled)
                        .accessibilityIdentifier("signing-appid-quota-error")
                } else if let records = center.appIDQuota {
                    LabeledContent(signCopy("本周已注册 App ID（苹果实时查询）",
                                            "App IDs registered (live from Apple)"),
                                   value: "\(records.count)")
                        .accessibilityIdentifier("signing-appid-quota-used")
                    if let remaining = AppIDQuotaPresentation.remaining(
                        used: records.count, teamIsFree: center.appIDQuotaTeamIsFree) {
                        LabeledContent(signCopy("剩余（按免费团队 7 天最多 10 个的政策计算）",
                                                "Remaining (computed from the free-team policy of 10 per 7 days)"),
                                       value: "\(remaining)")
                            .accessibilityIdentifier("signing-appid-quota-remaining")
                    } else {
                        LabeledContent(signCopy("剩余", "Remaining"),
                                       value: signCopy("付费团队无此周限额，苹果未返回剩余数",
                                                       "Paid teams have no such weekly cap; Apple returns no remaining count"))
                    }
                } else if center.overview.appleIDUsername == nil {
                    Text(signCopy("尚未登录 Apple ID。登录后这里会向苹果实时查询已注册的 App ID；未登录时不显示任何余量数字。",
                                  "No Apple ID is signed in. After sign-in this page queries Apple live for registered App IDs; no quota numbers are shown while signed out."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("signing-appid-quota-signed-out")
                } else {
                    Text(signCopy("尚未查询。点下方按钮向苹果查询当前团队已注册的 App ID。",
                                  "Not queried yet. Use the button below to query Apple for this team's registered App IDs."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    Task { await center.refreshAppIDQuota() }
                } label: {
                    Label(signCopy("向苹果查询 App ID 余量", "Query Apple for App ID quota"),
                          systemImage: "arrow.clockwise")
                }
                .disabled(center.appIDQuotaLoading || center.busy
                          || center.overview.appleIDUsername == nil)
                .accessibilityIdentifier("signing-appid-quota-refresh")
            } header: {
                Text(signCopy("App ID 余量", "App ID quota"))
            } footer: {
                Text(signCopy("已用数来自查询当刻苹果返回的列表，不是本机推算。查询失败会直接显示失败原因，不会用旧数据或写死的数字代替。",
                              "The used count comes from Apple's list at query time, not from a local estimate. A failed query shows its reason; stale or hard-coded numbers are never substituted."))
            }
            if let records = center.appIDQuota, !records.isEmpty {
                Section {
                    ForEach(records) { record in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.identifier).font(.footnote.monospaced())
                            Text(record.name).font(.footnote).foregroundStyle(.secondary)
                            if let expiry = record.expirationDate
                                ?? center.appIDQuotaProfileExpiry[record.identifier] {
                                Text(signCopy("对应描述文件到期 ", "Matching profile expires ")
                                     + expiry.formatted(date: .abbreviated, time: .shortened)
                                     + "（" + signingRemainingText(expiry: expiry) + "）")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text(signCopy("到期时间：苹果未返回，本机也没有该 App ID 的已保存描述文件",
                                              "Expiry: Apple did not return one and no saved profile exists for this App ID on this device"))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("signing-appid-quota-row")
                    }
                } header: {
                    Text(signCopy("已注册 App ID 明细", "Registered App IDs"))
                }
            }
        }
        .lilaPageBackground()
        .navigationTitle(signCopy("App ID 余量", "App ID quota"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Activation set (free-account slots)

/// Slot accounting for the activation page. The free-team
/// app cap is 3 concurrently active apps; which records count
/// toward it is decided by `SignedAppRecord.slotActive`, so a
/// suspended record (a system-recorded renewal pause) still
/// counts and only a user deactivation frees a slot.
enum ActivationSetPresentation {
    static let freeAppLimit = 3

    static func activeCount(_ records: [SignedAppRecord]) -> Int {
        records.filter(\.slotActive).count
    }

    static func freeSlots(_ records: [SignedAppRecord], teamIsFree: Bool?) -> Int? {
        guard teamIsFree == true else { return nil }
        return max(0, freeAppLimit - activeCount(records))
    }
}

struct SignedAppActivationView: View {
    @ObservedObject private var center = SigningCenter.shared

    var body: some View {
        Form {
            Section {
                let records = center.overview.signedApps
                LabeledContent(signCopy("激活集（当前记录）", "Active set (current records)"),
                               value: "\(ActivationSetPresentation.activeCount(records))")
                    .accessibilityIdentifier("signing-activation-count")
                if let free = ActivationSetPresentation.freeSlots(
                    records, teamIsFree: center.overview.appleIDTeamIsFree) {
                    LabeledContent(signCopy("免费账号剩余槽位（上限 3 个应用）",
                                            "Free-account slots left (cap: 3 apps)"),
                                   value: "\(free)")
                        .accessibilityIdentifier("signing-activation-free-slots")
                } else {
                    Text(signCopy("当前团队不是免费个人团队，或团队类型未读取到：3 个应用的槽位上限只适用于免费账号，这里仍可管理激活集。",
                                  "The current team is not a free personal team, or its type could not be read: the 3-app slot cap applies to free accounts only; the active set can still be managed here."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if center.overview.registryUnreadable {
                    Text(signCopy("续签记录无法读取，下方列表不完整。",
                                  "Renewal records could not be read; the list below is incomplete."))
                        .font(.footnote).foregroundStyle(.orange)
                }
            } header: {
                Text(signCopy("激活集", "Active set"))
            } footer: {
                Text(signCopy("停用只是把应用移出激活集并停止其自动续签：记录、续签缓存与设备上已安装的应用都保留。续签已暂停（suspended）的应用是系统因未安装、缓存缺失等原因记录的暂停，与手动停用是两回事：它仍占槽位，重新激活也不会自动解除暂停，需在签名页用「恢复续签」处理。",
                              "Deactivating only removes an app from the active set and stops its auto-renewal: the record, renewal cache and the installed app are all kept. A renewal-paused (suspended) app is a system-recorded pause (not installed, cache missing, …) and is different from a manual deactivation: it still occupies a slot, and re-activating does not clear the pause — resume it from the Signing page."))
            }
            Section {
                if center.overview.signedApps.isEmpty {
                    Text(signCopy("暂无已签应用记录。先在签名页导入并安装其他应用，这里才会出现可管理的记录。",
                                  "No signed-app records yet. Import and install another app from the Signing page first."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(center.overview.signedApps) { app in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.bundleID).font(.footnote.monospaced())
                        Text(signCopy("版本 \(app.version) (\(app.build)) · 到期 ",
                                      "Version \(app.version) (\(app.build)) · expires ")
                             + app.expiry.formatted(date: .abbreviated, time: .shortened)
                             + "（" + signingRemainingText(expiry: app.expiry) + "）")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let suspension = app.suspension {
                            Text(signCopy("续签已暂停：", "Renewal paused: ")
                                 + signingSuspensionDescription(suspension))
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        Toggle(app.slotActive
                               ? signCopy("已激活（占槽位）", "Active (occupies a slot)")
                               : signCopy("已停用（不占槽位）", "Deactivated (no slot)"),
                               isOn: Binding(
                                   get: { app.slotActive },
                                   set: { value in
                                       Task { await center.setSignedAppActive(app, active: value) }
                                   }))
                            .disabled(center.busy)
                            .accessibilityIdentifier("signing-activation-toggle")
                    }
                }
            } header: {
                Text(signCopy("已签应用", "Signed apps"))
            }
        }
        .lilaPageBackground()
        .navigationTitle(signCopy("应用激活管理", "App activation"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview() }
    }
}
