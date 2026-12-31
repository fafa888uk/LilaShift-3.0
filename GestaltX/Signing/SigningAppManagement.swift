// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers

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

// MARK: - Per-app settings page

/// Aggregated page for one signed app: its data containers
/// (the clone records of the same original app), storage use
/// measured through the cache-clean channel, temporary-data
/// cleaning through that same channel, expiry state and the
/// existing renewal entry. iOS provides no last-opened time
/// for other apps, so the page shows the record's own
/// timestamps and says the last-used time is unavailable
/// instead of inventing one.
struct SignedAppDetailView: View {
    let bundleID: String
    @ObservedObject private var center = SigningCenter.shared
    @State private var storage: (caches: Int64, tmp: Int64)?
    @State private var storageFailed = false
    @State private var cleanReport = ""
    @State private var working = false

    private var record: SignedAppRecord? {
        center.overview.signedApps.first { $0.bundleID == bundleID }
    }

    /// Every record belonging to the same original app: the
    /// record itself plus its renamed clones (and, when this
    /// record is a clone, the original and sibling clones).
    private var containerRecords: [SignedAppRecord] {
        guard let record else { return [] }
        let origin = record.renamedFrom ?? record.bundleID
        return center.overview.signedApps.filter {
            $0.bundleID == origin || $0.renamedFrom == origin || $0.bundleID == record.bundleID
        }
    }

    private var containerURLs: [URL] {
        ContainerInventory.containers(for: bundleID).map { URL(fileURLWithPath: $0) }
    }

    var body: some View {
        Form {
            if let record {
                Section {
                    LabeledContent(signCopy("包名", "Bundle ID"), value: record.bundleID)
                    if let renamedFrom = record.renamedFrom {
                        LabeledContent(signCopy("原包名（克隆来源）", "Original bundle ID (clone source)"),
                                       value: renamedFrom)
                    }
                    if let stripped = record.strippedComponentIDs, !stripped.isEmpty {
                        // Display source for the strip set: these
                        // components were removed with the user's
                        // confirmation at install time, so they are
                        // listed as stripped — never reported as
                        // missing-profile anomalies — and renewal
                        // re-applies the same set from this record.
                        LabeledContent(signCopy("已剥离扩展", "Stripped extensions"),
                                       value: signCopy("\(stripped.count) 个", "\(stripped.count)"))
                        ForEach(stripped, id: \.self) { component in
                            Text(verbatim: component)
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    LabeledContent(signCopy("版本", "Version"),
                                   value: "\(record.version) (\(record.build))")
                    LabeledContent(signCopy("签名记录时间", "Recorded (signed) at"),
                                   value: record.signedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent(signCopy("最近使用", "Last used"),
                                   value: signCopy("系统未提供其他应用的最近打开时间，无法显示",
                                                   "iOS does not provide other apps' last-opened time; unavailable"))
                    if let suspension = record.suspension {
                        Text(signCopy("续签已暂停：", "Renewal paused: ")
                             + signingSuspensionDescription(suspension))
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    LabeledContent(signCopy("激活状态", "Activation"),
                                   value: record.slotActive
                                       ? signCopy("已激活（占槽位）", "Active (occupies a slot)")
                                       : signCopy("已停用", "Deactivated"))
                } header: {
                    Text(signCopy("应用信息", "App info"))
                }
                Section {
                    if containerRecords.count <= 1 {
                        Text(signCopy("该应用只有一个数据容器（本记录）。改包名克隆会在「数据容器管理」里与本记录成组出现。",
                                      "This app has one data container (this record). Renamed clones appear grouped with it under Data containers."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(containerRecords) { item in
                        if item.bundleID == bundleID {
                            LabeledContent(signCopy("当前容器", "Current container"),
                                           value: item.bundleID)
                        } else {
                            NavigationLink {
                                SignedAppDetailView(bundleID: item.bundleID)
                            } label: {
                                LabeledContent(signCopy("容器", "Container"), value: item.bundleID)
                            }
                        }
                    }
                } header: {
                    Text(signCopy("数据容器", "Data container"))
                }
                Section {
                    if working {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(signCopy("正在处理…", "Working…"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if let storage {
                        LabeledContent(signCopy("缓存占用（Library/Caches）", "Cache (Library/Caches)"),
                                       value: ByteCountFormatter.string(fromByteCount: storage.caches,
                                                                        countStyle: .file))
                        LabeledContent(signCopy("临时数据占用（tmp）", "Temporary data (tmp)"),
                                       value: ByteCountFormatter.string(fromByteCount: storage.tmp,
                                                                        countStyle: .file))
                    } else {
                        Text(storageFailed
                             ? signCopy("容器不可达，无法计量存储占用（访问通道不可用或应用未安装）。",
                                        "The container is unreachable, so storage cannot be measured (access channel unavailable or the app is not installed).")
                             : signCopy("尚未计量。", "Not measured yet."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        measure()
                    } label: {
                        Label(signCopy("计量存储占用", "Measure storage"), systemImage: "chart.pie")
                    }
                    .disabled(working)
                    .accessibilityIdentifier("signing-app-measure-storage")
                    Button(role: .destructive) {
                        cleanTemporary()
                    } label: {
                        Label(signCopy("清临时数据（缓存 + tmp）", "Clear temporary data (cache + tmp)"),
                              systemImage: "trash")
                    }
                    .disabled(working || containerURLs.isEmpty)
                    .accessibilityIdentifier("signing-app-clean-temp")
                    if !cleanReport.isEmpty {
                        Text(cleanReport).font(.footnote).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } header: {
                    Text(signCopy("存储", "Storage"))
                } footer: {
                    Text(signCopy("计量与清理都走缓存清理通道，只动 Library/Caches 与 tmp，受保护目录（钥匙串、偏好、数据库等）一律拒绝；清理结果以清后回读为准。",
                                  "Measurement and cleaning both go through the cache-clean channel and only touch Library/Caches and tmp; protected locations (Keychain, preferences, databases, …) are always refused. Results are read back after cleaning."))
                }
                Section {
                    LabeledContent(signCopy("到期", "Expires"),
                                   value: record.expiry.formatted(date: .abbreviated, time: .shortened)
                                       + "（" + signingRemainingText(expiry: record.expiry) + "）")
                    Button {
                        Task { await center.renewSignedApp(record) }
                    } label: {
                        Label(signCopy("立即续签", "Renew now"),
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(center.busy || center.overview.certificateExpiry == nil)
                    .accessibilityIdentifier("signing-app-renew")
                    NavigationLink {
                        SignedAppActivationView()
                    } label: {
                        Label(signCopy("在激活管理中调整", "Adjust in activation management"),
                              systemImage: "switch.2")
                    }
                } header: {
                    Text(signCopy("到期与续签", "Expiry and renewal"))
                }
            } else {
                Section {
                    Text(signCopy("这条签名记录已不在列表中（可能已被移除）。返回签名页刷新后重试。",
                                  "This signing record is no longer listed (it may have been removed). Go back and refresh."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .lilaPageBackground()
        .navigationTitle(signCopy("应用设置", "App settings"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview(); measure() }
    }

    private func measure() {
        let urls = containerURLs
        guard !urls.isEmpty else { storage = nil; storageFailed = true; return }
        working = true
        Task.detached {
            var caches: Int64 = 0
            var tmp: Int64 = 0
            var any = false
            for url in urls {
                if let measured = CacheCleanEngine.measureAppCache(containerRoot: url) {
                    caches += measured.caches
                    tmp += measured.tmp
                    any = true
                }
            }
            let result: (Int64, Int64)? = any ? (caches, tmp) : nil
            await MainActor.run {
                working = false
                if let result { storage = result; storageFailed = false }
                else { storage = nil; storageFailed = true }
            }
        }
    }

    private func cleanTemporary() {
        let urls = containerURLs
        guard !urls.isEmpty else { return }
        working = true
        Task.detached {
            var freed: Int64 = 0
            var failures: [String] = []
            for url in urls {
                let result = CacheCleanEngine.cleanAppCache(containerRoot: url)
                freed += result.freedBytes
                failures += result.failures
            }
            let report = failures.isEmpty
                ? signCopy("已清理临时数据，回读确认释放 "
                           + ByteCountFormatter.string(fromByteCount: freed, countStyle: .file) + "。",
                           "Temporary data cleared; read-back confirms "
                           + ByteCountFormatter.string(fromByteCount: freed, countStyle: .file) + " freed.")
                : signCopy("清理未完全成功：", "Cleaning did not fully succeed: ")
                    + failures.joined(separator: "；")
            await MainActor.run {
                working = false
                cleanReport = report
            }
            measure()
        }
    }
}

// MARK: - Data containers (renamed clones)

/// Grouping for the container page: a clone is an existing
/// renamed-install record (`renamedFrom` names its original
/// app), so one original app and all its clones form one
/// group. No new container mechanism is introduced — iOS
/// gives each renamed install its own system data container,
/// and this page manages those records.
enum CloneGroupPresentation {
    struct Group: Identifiable {
        let origin: String
        let records: [SignedAppRecord]
        var id: String { origin }
        var clones: [SignedAppRecord] { records.filter { $0.renamedFrom != nil } }
    }

    static func groups(_ records: [SignedAppRecord]) -> [Group] {
        var byOrigin: [String: [SignedAppRecord]] = [:]
        for record in records {
            byOrigin[record.renamedFrom ?? record.bundleID, default: []].append(record)
        }
        return byOrigin.map { Group(origin: $0.key, records: $0.value.sorted { $0.bundleID < $1.bundleID }) }
            .sorted { $0.origin < $1.origin }
    }
}

struct DataContainerManagementView: View {
    @ObservedObject private var center = SigningCenter.shared
    @State private var pickingClone = false
    private struct CloneConfirmation {
        let pending: PendingImport
        let target: String
    }
    @State private var cloneConfirmation: CloneConfirmation?
    @State private var confirmRemoveClone: SignedAppRecord?
    @State private var note = ""

    var body: some View {
        Form {
            Section {
                Label(signCopy("多开类应用有封号风险：例如微信等应用的多开副本可能被其服务方封号，紫序不承诺防封。是否使用多开副本由你自行决定与承担。",
                               "Multi-open copies can get accounts banned: copies of apps such as WeChat may be banned by their service provider, and LilaShift makes no anti-ban promise. Using a clone is your own decision and risk."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("signing-clone-ban-warning")
                Text(signCopy("这里的每个「容器」都是一次改包名安装：包名不同，系统就给它独立的数据容器。切换指把某个副本设为激活集中的当前副本（其余副本停用），不是在同一个安装里热切换数据。",
                              "Each container here is one renamed install: a different bundle ID gets its own system data container. Switching means making one copy the active one in the activation set (the others are deactivated); it is not hot-swapping data inside one install."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text(signCopy("说明", "About"))
            }
            Section {
                Button {
                    pickingClone = true
                } label: {
                    Label(signCopy("导入 IPA 新建克隆", "Import an IPA to create a clone"),
                          systemImage: "plus.square.on.square")
                }
                .disabled(center.busy)
                .accessibilityIdentifier("signing-clone-create")
                if !note.isEmpty {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if center.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(center.message.isEmpty
                             ? signCopy("正在处理…", "Working…") : center.message)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(signCopy("新建克隆", "New clone"))
            } footer: {
                Text(signCopy("新建克隆走现有改包名重签流程：导入 IPA 后，用当前证书绑定包名改名签名并安装。当前证书不能改名签名时（没有可用的改名目标），会直接说明，不会假装已创建。",
                              "A new clone uses the existing rename-on-sign flow: after importing the IPA it is renamed to the current certificate's bound identifier, signed and installed. When the saved certificate offers no rename target, the page says so instead of pretending a clone was created."))
            }
            ForEach(CloneGroupPresentation.groups(center.overview.signedApps)) { group in
                Section {
                    ForEach(group.records) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.bundleID).font(.footnote.monospaced())
                            Text(record.renamedFrom == nil
                                 ? signCopy("原应用安装", "Original install")
                                 : signCopy("克隆（改包名安装）", "Clone (renamed install)"))
                                .font(.footnote).foregroundStyle(.secondary)
                            Text(signCopy("到期 ", "Expires ")
                                 + record.expiry.formatted(date: .abbreviated, time: .shortened)
                                 + " · " + (record.slotActive
                                     ? signCopy("当前激活", "Currently active")
                                     : signCopy("已停用", "Deactivated")))
                                .font(.footnote).foregroundStyle(.secondary)
                            HStack {
                                NavigationLink {
                                    SignedAppDetailView(bundleID: record.bundleID)
                                } label: {
                                    Text(signCopy("容器设置", "Container settings"))
                                }
                                if !record.slotActive {
                                    Button(signCopy("切换到此容器", "Switch to this container")) {
                                        Task { await switchTo(record, in: group) }
                                    }
                                    .accessibilityIdentifier("signing-clone-switch")
                                }
                                if record.renamedFrom != nil {
                                    Button(signCopy("删除克隆记录", "Delete clone record"),
                                           role: .destructive) {
                                        confirmRemoveClone = record
                                    }
                                    .accessibilityIdentifier("signing-clone-delete")
                                }
                            }
                        }
                    }
                } header: {
                    Text(group.origin)
                }
            }
            if center.overview.signedApps.isEmpty {
                Section {
                    Text(signCopy("暂无已签应用记录，也就没有可管理的容器。先在签名页安装应用，或用上方入口新建克隆。",
                                  "No signed-app records, so there are no containers to manage yet. Install an app from the Signing page, or create a clone above."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .lilaPageBackground()
        .navigationTitle(signCopy("数据容器管理", "Data containers"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview() }
        .sheet(isPresented: $pickingClone) {
            SigningFilePicker(allowsMultipleSelection: false) { urls in
                guard let url = urls.first else { return }
                Task { await createClone(from: url) }
            }
            .ignoresSafeArea()
        }
        .confirmationDialog(signCopy("确认新建副本？", "Create a new copy?"),
                            isPresented: Binding(get: { cloneConfirmation != nil },
                                                 set: { if !$0 { cloneConfirmation = nil } }),
                            titleVisibility: .visible, presenting: cloneConfirmation) { request in
            Button(signCopy("确认安装副本", "Install copy")) {
                Task { await installClone(request.pending, target: request.target) }
            }
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        } message: { request in
            Text(signCopy("\(request.pending.displayText) → \(request.target)。系统中已有相同目标包名的应用时，可能被覆盖。",
                          "\(request.pending.displayText) → \(request.target). An existing app using the target identifier may be replaced."))
        }
        .confirmationDialog(
            confirmRemoveClone.map {
                signCopy("删除克隆 \($0.bundleID) 的续签记录与缓存？设备上已安装的副本不会被本页删除（请在主屏幕卸载），之后不再自动续签它。",
                         "Delete the renewal record and cache for clone \($0.bundleID)? The installed copy is not removed by this page (uninstall it from the Home Screen); it will no longer auto-renew.")
            } ?? "",
            isPresented: Binding(get: { confirmRemoveClone != nil },
                                 set: { if !$0 { confirmRemoveClone = nil } }),
            titleVisibility: .visible) {
            Button(signCopy("删除记录与缓存", "Delete record and cache"), role: .destructive) {
                if let clone = confirmRemoveClone {
                    confirmRemoveClone = nil
                    Task { await center.removeSignedApp(clone, clearCache: true) }
                }
            }
        }
    }

    /// Switching containers = activation-set bookkeeping over
    /// the existing record path: the chosen record is
    /// activated, its group siblings are deactivated.
    private func switchTo(_ record: SignedAppRecord,
                          in group: CloneGroupPresentation.Group) async {
        for sibling in group.records where sibling.bundleID != record.bundleID && sibling.slotActive {
            await center.setSignedAppActive(sibling, active: false)
        }
        await center.setSignedAppActive(record, active: true)
    }

    /// Creates a clone strictly through the existing
    /// import + rename-on-sign install flow.
    private func createClone(from url: URL) async {
        note = ""
        guard await center.importIPA(url) else {
            note = center.message
            return
        }
        guard center.overview.pendingRenameCandidates.count <= 1 else {
            note = signCopy("有多个目标包名，已暂停。请回到签名页自行选择并确认。",
                            "Multiple targets are available. Choose and confirm one on the signing page.")
            return
        }
        guard let pending = center.overview.pendingImport,
              let target = center.overview.pendingRenameCandidates.first,
              target != pending.bundleID else {
            note = signCopy("没有可用的克隆目标。已保留待安装包，请返回签名页核对签名条件。",
                            "No clone target is available. The package is pending; check the signing page.")
            return
        }
        cloneConfirmation = CloneConfirmation(pending: pending, target: target)
    }

    private func installClone(_ pending: PendingImport, target: String) async {
        guard !center.overview.registryUnreadable,
              !center.overview.signedApps.contains(where: { $0.bundleID == target }) else {
            note = signCopy("目标包名已有记录或记录暂时不可读，已停止新建副本。请先检查应用列表。",
                            "The target is already recorded or records are unreadable. Review the app list before creating a copy.")
            return
        }
        let ok = await center.installPending(pending, renameTarget: target)
        note = ok && !center.messageFailed
            ? signCopy("克隆已创建并安装：\(target)。回签名页或本页刷新可看到它的记录。",
                       "Clone created and installed: \(target). Its record appears here and on the Signing page.")
            : center.message
    }
}

// MARK: - Pairing records (unified entry)

/// Unified management entry for the DVT install channel's
/// pairing record: status, import and forget-and-re-pair,
/// all over the existing `DVTPairingStore`. The record stays
/// in the device Keychain exactly as before — this page adds
/// no new pairing mechanism and changes no pairing
/// behaviour; it only gathers what was previously spread
/// across the DVT page and the pairing-channel card into one
/// place. Wording matches the BackupsViews coverage note:
/// pairing is kept in the Keychain, and forgetting it here
/// means pairing again.
struct PairingManagementView: View {
    @ObservedObject private var center = SigningCenter.shared
    @State private var hasRecord: Bool?
    @State private var peerText = ""
    @State private var importing = false
    @State private var confirmingForget = false
    @State private var confirmingReplacement = false
    @State private var status = ""
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                LabeledContent(signCopy("配对记录", "Pairing record"),
                               value: hasRecord == nil
                                   ? signCopy("未确认（钥匙串暂时不可读）", "Unknown (Keychain temporarily unreadable)")
                                   : (hasRecord == true
                                       ? signCopy("已保存（本机钥匙串）", "Saved (device Keychain)")
                                       : signCopy("未保存", "Not saved")))
                    .accessibilityIdentifier("signing-pairing-status")
                if !peerText.isEmpty {
                    LabeledContent(signCopy("上次记录的设备", "Last recorded device"), value: peerText)
                }
                Text(signCopy("已保存文件不代表已连接，实际连接时会再次验证。",
                              "A saved file is not a connection. Pairing is verified when connecting."))
                    .font(.footnote).foregroundStyle(.secondary)
                Text(signCopy("配对记录只保存在本机钥匙串，不随备份恢复（与备份页的覆盖说明一致）：备份不包含配对，遗忘后需要在配对入口重新配对。",
                              "The pairing record lives only in the device Keychain and is not restored from backups (matching the coverage note on the Backups page): backups do not include pairing, and after forgetting it you pair again from the pairing entry."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text(signCopy("状态", "Status"))
            }
            Section {
                if hasRecord == false {
                    NavigationLink {
                        DVTLocationPage()
                    } label: {
                        Label(signCopy("前往本机配对", "Pair this device"), systemImage: "link")
                    }
                }
                Button {
                    refresh()
                    if hasRecord == true {
                        confirmingReplacement = true
                    } else if hasRecord == false {
                        importing = true
                    } else {
                        failed = true
                        status = signCopy("请解锁后重新检查配对状态。", "Unlock and recheck pairing status.")
                    }
                } label: {
                    Label(signCopy("导入配对文件", "Import pairing file"),
                          systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("signing-pairing-import")
                Button {
                    status = ""
                    refresh()
                    Task { await center.readOverview() }
                } label: {
                    Label(signCopy("重新检查状态", "Recheck status"), systemImage: "arrow.clockwise")
                }
                .accessibilityIdentifier("signing-pairing-recheck")
                Button(role: .destructive) {
                    confirmingForget = true
                } label: {
                    Label(signCopy("遗忘配对（重配）", "Forget pairing (re-pair)"),
                          systemImage: "trash")
                }
                .disabled(hasRecord != true)
                .accessibilityIdentifier("signing-pairing-forget")
                if !status.isEmpty {
                    Text(status).font(.footnote)
                        .foregroundStyle(failed ? Color.red : Color.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text(signCopy("管理", "Manage"))
            } footer: {
                Text(signCopy("遗忘只删本机钥匙串里的配对记录（配对文件、主机标识与配对设备信息）；设备一侧的配对记录不会被这边删除，需要时在设备上另行移除。遗忘后，本机安装通道在重新配对前不可用。",
                              "Forgetting deletes only this device's Keychain pairing record (pairing file, host identity and paired-device info); the record on the device side is not deleted from here. Until you pair again, the local install channel is unavailable."))
            }
        }
        .lilaPageBackground()
        .navigationTitle(signCopy("配对文件管理", "Pairing file"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview(); refresh() }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.data, .propertyList]) { result in
            importPairing(result)
        }
        .confirmationDialog(signCopy("导入将替换已有配对文件。请仅选择本机的可信文件，格式正确不代表能连接。",
                                     "Importing replaces the current file. Only choose a trusted file for this device. Format alone does not guarantee a connection."),
                            isPresented: $confirmingReplacement, titleVisibility: .visible) {
            Button(signCopy("选择替换文件", "Choose replacement"), role: .destructive) { importing = true }
        }
        .confirmationDialog(signCopy("遗忘本机配对记录？之后需要重新配对才能用本机安装通道安装与续签。",
                                     "Forget this device's pairing record? The local install channel will need a new pairing before installing or renewing."),
                            isPresented: $confirmingForget, titleVisibility: .visible) {
            Button(signCopy("遗忘配对", "Forget pairing"), role: .destructive) { forget() }
        }
    }

    private func refresh() {
        do {
            let store = DVTPairingStore()
            hasRecord = try store.hasPairingFile()
            if hasRecord == true, let peer = try? store.loadPeerDevice() {
                peerText = peer.name.isEmpty ? peer.model : "\(peer.name) · \(peer.model)"
            } else {
                peerText = ""
            }
        } catch {
            hasRecord = nil
            peerText = ""
        }
    }

    private func importPairing(_ result: Result<URL, Error>) {
        switch result {
        case .failure:
            status = signCopy("未能选取配对文件，请重试。", "Could not select the pairing file. Retry.")
            failed = true
        case .success(let url):
            let data: Data
            do {
                data = try SigningArchive.read(url, limit: 999_999)
            } catch {
                status = signCopy("配对文件读取失败、为空或超出大小限制，未保存。",
                                  "Unreadable, empty or oversized pairing file. Nothing was saved.")
                failed = true
                return
            }
            let bytes = DVTSecureBytes(data)
            defer { bytes.wipe() }
            do {
                // Use the transport's existing parser, without initiating a connection.
                _ = try DVTFFIPairingFile.fromBytes(bytes)
            } catch {
                status = signCopy("配对文件格式无效，原有记录未更改。",
                                  "Invalid pairing file. Existing records are unchanged.")
                failed = true
                return
            }
            do {
                try DVTPairingStore().savePairingFile(bytes)
                status = signCopy("配对文件已保存到本机钥匙串，连接时验证。",
                                  "Pairing file saved to the device Keychain. It will be verified on connection.")
                failed = false
                refresh()
                Task { await center.readOverview() }
            } catch {
                status = signCopy("配对记录保存或回读未通过。请解锁后核对本机记录。",
                                  "The pairing record could not be saved or verified. Unlock and check the device record.")
                failed = true
                refresh()
                Task { await center.readOverview() }
            }
        }
    }

    private func forget() {
        do {
            try DVTPairingStore().deleteAll()
            status = signCopy("已遗忘本机配对记录。请在配对入口重新配对。",
                              "Pairing record forgotten. Pair again from the pairing entry.")
            failed = false
        } catch {
            status = signCopy("配对记录清理未核实，请解锁后检查本机状态。",
                              "Pairing cleanup was not verified. Unlock and check the device record.")
            failed = true
        }
        refresh()
        Task { await center.readOverview() }
    }
}
