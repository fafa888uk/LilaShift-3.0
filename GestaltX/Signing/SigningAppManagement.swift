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
