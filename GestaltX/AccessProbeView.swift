// SPDX-License-Identifier: GPL-3.0-only
//
//  AccessProbeView.swift
//  P-02: the one-page access probe. The app's diagnostics
//  were strong but scattered — a findings report in the
//  diagnostics centre, GX-layer diagnostics dictionaries,
//  Gestalt probes, eligibility checkups — and none of them
//  answered the single question a field report actually
//  asks: "does access work on this device, channel by
//  channel, right now?"
//
//  This page runs that probe on an explicit tap only (a run
//  performs one real acquisition attempt, so it is never
//  fired implicitly by a view refresh):
//    1. signing summary (signed / effective App Groups);
//    2. build-string syntax gate (syntax only, never a
//       blessed-build whitelist);
//    3. one explicit live-route retry — the failure latches
//       are reset first, because this tap IS the explicit
//       retry the P-01 latch contract names — settled by the
//       bounded probe and judged by AccessSupportPolicy;
//    4. per-channel readouts from the diagnostics that
//       already exist (MG token layer, hotd0g parent grant,
//       App Group containers, direct-container inspection,
//       customization route selection);
//    5. a real read of the MobileGestalt cache file, with
//       its byte count.
//  Every line is then written to the session log, so a
//  screenshot of this page plus the exported log settle a
//  support case in one look. The probe writes nothing to
//  the device: the cache is only read.

import SwiftUI

struct AccessProbeCheck: Identifiable, Equatable {
    let id: String
    let title: String
    let verdict: AccessSupportPolicy.Verdict
    let detail: String
}

struct AccessProbeCard: View {
    @EnvironmentObject private var model: GestaltManager

    @State private var checks: [AccessProbeCheck] = []
    @State private var running = false
    @State private var ranAt: Date?
    @State private var persistenceMismatches: [PersistenceFingerprint.Mismatch] = []
    @State private var persistenceChecked = false

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "stethoscope")
                    Text(LilaCopy.localized("访问探针", "Access Probe"))
                        .font(.headline)
                    Spacer()
                    if running { ProgressView() }
                }
                Text(LilaCopy.localized("运行一次真实访问尝试，逐通道报告：签名、路线、令牌层、App Group 与 MobileGestalt 缓存读取。结果写入会话日志，不修改设备上的任何内容。", "Runs one real access attempt and reports every channel: signing, route, token layer, App Groups, and a read of the MobileGestalt cache. Results are written to the session log. Nothing on the device is modified."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    runProbe()
                } label: {
                    Label(LilaCopy.localized("运行访问探针", "Run access probe"), systemImage: "play.circle")
                }
                .disabled(running)

                if let ranAt {
                    Text(String(format: LilaCopy.localized("上次运行：%@", "Last run: %@"),
                                ranAt.formatted(date: .abbreviated, time: .standard)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Persistence self-check (line E): a read-only
                // compare of the fingerprints recorded at the
                // unified write entry against the cache as it
                // reads now. It runs on page open — unlike the
                // probe above it performs no acquisition attempt
                // and writes nothing to the device.
                if persistenceChecked {
                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(LilaCopy.localized("持久性自检", "Persistence self-check"))
                            .font(.subheadline).bold()
                    }
                    if persistenceMismatches.isEmpty {
                        Text(LilaCopy.localized("已记录的写入与当前缓存一致，未发现被系统恢复的键。", "Recorded writes still match the current cache; no key looks reverted by the system."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(persistenceMismatches, id: \.key) { mismatch in
                            Text(String(format: LilaCopy.localized("%@：疑似被系统恢复（当前值与写入指纹不一致）", "%@: suspected reverted by the system (current value differs from the write fingerprint)"), mismatch.key))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    }
                }

                ForEach(checks) { check in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: symbol(for: check.verdict))
                            .foregroundStyle(color(for: check.verdict))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(check.title).font(.subheadline).bold()
                                Text(check.verdict.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(check.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(GlassTokens.cardPadding)
        }
        .onAppear { refreshPersistence() }
    }

    // MARK: - Persistence self-check

    private func refreshPersistence() {
        let mismatches = PersistenceFingerprint.mismatchesAgainstCurrentCache()
        persistenceMismatches = mismatches
        persistenceChecked = true
        for mismatch in mismatches {
            model.appendSessionLog("[persistence] \(mismatch.key): suspected reverted by the system (current: \(mismatch.currentHash ?? "absent"))")
        }
    }

    private func symbol(for verdict: AccessSupportPolicy.Verdict) -> String {
        switch verdict {
        case .works: return "checkmark.circle.fill"
        case .limited: return "exclamationmark.circle.fill"
        case .unavailable: return "xmark.circle.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    private func color(for verdict: AccessSupportPolicy.Verdict) -> Color {
        switch verdict {
        case .works: return .green
        case .limited: return .orange
        case .unavailable: return .red
        case .unknown: return .secondary
        }
    }

    // MARK: - Probe run

    private func runProbe() {
        guard !running else { return }
        running = true
        Task {
            let results = await Self.collect()
            checks = results
            ranAt = Date()
            running = false
            model.appendSessionLog("[access-probe] run finished: "
                + results.map { "\($0.title)=\($0.verdict.rawValue)" }.joined(separator: ", "))
            for check in results {
                model.appendSessionLog("[access-probe] \(check.title): \(check.verdict.rawValue) — \(check.detail)")
            }
            model.drainAccessRouteTransitions()
        }
    }

    /// The whole collection runs off the main actor: the
    /// bounded probe and the diagnostics reads can each take
    /// seconds on a failing route.
    private static func collect() async -> [AccessProbeCheck] {
        var out: [AccessProbeCheck] = []

        // 1. Signing summary.
        let signed = GXEntitlementsReader.signedAppGroups()
        let effective = GXEntitlementsReader.effectiveAppGroups() ?? []
        out.append(AccessProbeCheck(
            id: "signing", title: LilaCopy.localized("签名", "Signing"),
            verdict: signed.isEmpty ? .unavailable : .works,
            detail: String(format: LilaCopy.localized("已签 App Group：%@ · 生效：%@", "Signed App Groups: %@ · Effective: %@"),
                           signed.isEmpty ? LilaCopy.localized("无", "none") : signed.joined(separator: ", "),
                           effective.isEmpty ? LilaCopy.localized("无", "none") : effective.joined(separator: ", "))))

        // 2. Build syntax gate (syntax only — an unknown but
        // well-formed build still earns its runtime probe).
        let build = SystemDeviceIdentitySource().osBuild
        let syntaxOK = AccessSupportPolicy.buildSyntaxValid(build)
        out.append(AccessProbeCheck(
            id: "build", title: LilaCopy.localized("构建号", "Build string"),
            verdict: syntaxOK ? .works : .unavailable,
            detail: String(format: LilaCopy.localized("系统构建 %@ — %@", "OS build %@ — %@"),
                           build ?? LilaCopy.localized("读不到", "unreadable"),
                           syntaxOK ? LilaCopy.localized("格式合法；是否支持由下方运行时探针决定", "well-formed; support is decided by the runtime probe below")
                                    : LilaCopy.localized("格式畸形；路线保持关闭（fail-closed）", "malformed; routes stay closed (fail-closed)"))))

        // 3. Explicit live-route retry. This tap is the
        // explicit retry, so the P-01 latches are reset first;
        // the bounded probe then re-races for real.
        AccessRouteState.shared.resetLatch(for: .worseQuery)
        AccessRouteState.shared.resetLatch(for: .mgCache)
        let outcome = await DeviceAccessProvider.probeLiveAccess()
        let verdict = AccessSupportPolicy.verdict(build: build, probe: outcome)
        let effectiveRoute = AccessRouteState.shared.effectiveRoute
        out.append(AccessProbeCheck(
            id: "route", title: LilaCopy.localized("实时访问路线", "Live access route"),
            verdict: verdict,
            detail: String(format: LilaCopy.localized("探针结果：%@ · 生效路线：%@ · 最近记录的失败：%@", "Probe outcome: %@ · Effective route: %@ · Last recorded failure: %@"),
                           "\(outcome)",
                           effectiveRoute?.displayName ?? LilaCopy.localized("尚无", "none yet"),
                           DeviceAccessProvider.lastLiveReadFailureText ?? LilaCopy.localized("无", "none"))))

        // 4a. MG token layer diagnostics.
        out.append(diagnosticsCheck(
            id: "mgtoken", title: LilaCopy.localized("MobileGestalt 令牌层", "MobileGestalt token layer"),
            diagnostics: GXMGTokenAccess.diagnostics() as? [String: Any] ?? [:],
            boolKeys: ["cachesWritable"]))

        // 4b. hotd0g parent-grant diagnostics.
        out.append(diagnosticsCheck(
            id: "hotd0g", title: LilaCopy.localized("父目录授权", "Parent grant"),
            diagnostics: GXHotd0gAccess.diagnostics() as? [String: Any] ?? [:],
            boolKeys: ["granted", "parentGranted"]))

        // 4c. App Group containers open.
        var openCount = 0
        for group in effective {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
                openCount += 1
            }
        }
        out.append(AccessProbeCheck(
            id: "groups", title: LilaCopy.localized("App Group 容器", "App Group containers"),
            verdict: effective.isEmpty ? .unavailable : (openCount == effective.count ? .works : .limited),
            detail: String(format: LilaCopy.localized("%d / %d 个生效组能打开容器。", "%d of %d effective groups open a container."),
                           openCount, effective.count)))

        // 4d. Direct-container inspection + cache read.
        let access = DeviceAccessProvider.access()
        var cacheDetail = ""
        var cacheVerdict: AccessSupportPolicy.Verdict = .unknown
        if let data = try? Data(contentsOf: URL(fileURLWithPath: GestaltKeys.devicePath)), !data.isEmpty {
            cacheDetail = String(format: LilaCopy.localized("缓存文件已读：%@。", "Cache file read: %@."),
                                 ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
            cacheVerdict = .works
        } else {
            cacheDetail = LilaCopy.localized("缓存文件无法直接读取。", "Cache file could not be read directly.")
            cacheVerdict = .limited
        }
        out.append(AccessProbeCheck(
            id: "mgcache", title: LilaCopy.localized("MobileGestalt 缓存", "MobileGestalt cache"),
            verdict: cacheVerdict,
            detail: "\(access.authorization.detailKey) \(cacheDetail)"))

        // 4e. Customization route selection (informational:
        // the selection delegates to the GX layer's single
        // route storage, so this reports, never re-judges).
        let routeValue = GXCustomizationAccess.selectedAccessRoute()
        let routeName = GXCustomizationAccess.accessRouteName(forValue: routeValue) ?? "\(routeValue)"
        out.append(AccessProbeCheck(
            id: "customization", title: LilaCopy.localized("定制路线", "Customization route"),
            verdict: .unknown,
            detail: String(format: LilaCopy.localized("已选路线：%@", "Selected route: %@"),
                           displayName(forDiagnosticsValue: routeName))))

        // 6. Persistence self-check: fingerprints recorded by
        // the unified write entry (GestaltFileStore.commit) vs
        // the cache as it reads now. A mismatch is the signature
        // of a system-side revert (e.g. at reboot); the per-key
        // list lands in the session log via runProbe's loop.
        let fpRecords = PersistenceFingerprint.records()
        let fpMismatches = PersistenceFingerprint.mismatchesAgainstCurrentCache()
        let fpDetail: String
        if fpRecords.isEmpty {
            if PersistenceFingerprint.suiteResetMarkedAt != nil {
                // The store was emptied by the suite move and the
                // reset is on record: say so, instead of claiming
                // no write ever landed — pre-move history existed
                // for upgraded installs and simply did not carry.
                fpDetail = LilaCopy.localized("指纹存储已随版本迁移重置，此前记录未结转。", "Fingerprint storage was reset by the version migration; earlier records were not carried over.")
            } else {
                fpDetail = LilaCopy.localized("尚无写入指纹记录（还没有经统一入口成功写入过）。", "No write fingerprints recorded yet (no write through the unified entry has succeeded).")
            }
        } else if fpMismatches.isEmpty {
            fpDetail = LilaCopy.localized("已记录的写入与当前缓存一致，未发现被系统恢复的键。", "Recorded writes still match the current cache; no key looks reverted by the system.")
        } else {
            fpDetail = fpMismatches.map {
                String(format: LilaCopy.localized("%@：疑似被系统恢复", "%@: suspected reverted by the system"), $0.key)
            }.joined(separator: " · ")
        }
        out.append(AccessProbeCheck(
            id: "persistence", title: LilaCopy.localized("持久性自检", "Persistence self-check"),
            verdict: fpRecords.isEmpty ? .unknown : (fpMismatches.isEmpty ? .works : .limited),
            detail: fpDetail))

        return out
    }

    /// Renders one diagnostics dictionary as a check: a
    /// known boolean key decides the verdict when present;
    /// the detail lists the scalar entries so the raw
    /// evidence is on the page, not paraphrased.
    private static func diagnosticsCheck(id: String, title: String,
                                         diagnostics: [String: Any],
                                         boolKeys: [String]) -> AccessProbeCheck {
        var verdict: AccessSupportPolicy.Verdict = diagnostics.isEmpty ? .unavailable : .unknown
        for key in boolKeys {
            if let number = diagnostics[key] as? NSNumber {
                verdict = number.boolValue ? .works : .unavailable
            }
        }
        let scalars = diagnostics
            .filter { $0.value is NSNumber || $0.value is String }
            .sorted { $0.key < $1.key }
            .prefix(12)
            .map { "\($0.key)=\(displayName(forDiagnosticsValue: $0.value))" }
        return AccessProbeCheck(
            id: id, title: title, verdict: verdict,
            detail: scalars.isEmpty ? LilaCopy.localized("尚无诊断记录。", "No diagnostics recorded yet.")
                                    : scalars.joined(separator: " · "))
    }

    /// Display-layer naming for the GX layer's internal route
    /// values. The diagnostics dictionaries and the GX route-name
    /// helper carry upstream codenames as values ("splork",
    /// "worse_query", and the combined "splork+legacy" mode);
    /// this page is a user surface, so the values are mapped to
    /// neutral route names here, at display time only. The
    /// internal values are parsed by other consumers
    /// (CacheTokenAccess reads `mode` for its legacyWin flag,
    /// GestaltManager reads `mode == "race"`), so they are never
    /// rewritten at the source.
    private static func displayName(forDiagnosticsValue value: Any) -> String {
        guard let string = value as? String else { return "\(value)" }
        switch string {
        case "splork":
            return LilaCopy.localized("缓存路线", "Cache route")
        case "worse_query":
            return LilaCopy.localized("查询路线", "Query route")
        case "splork+legacy":
            return LilaCopy.localized("缓存路线+旧查询", "Cache route + legacy query")
        default:
            return string
        }
    }
}
