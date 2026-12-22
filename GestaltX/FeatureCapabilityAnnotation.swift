// SPDX-License-Identifier: GPL-3.0-only
// Feature capability annotation (next-version item 9) — ONE unified
// annotation model for every registered feature: availability
// (available / unavailable / experimental / undetermined), the
// prerequisites with their REAL satisfaction state, and a
// recommendation (recommended / not recommended / as-needed /
// undetermined) with a one-line reason.
//
// Honesty rules, inherited from `CompatibilityStatus` and
// `FeatureCardDetail`:
// - Every judgement input is a real reading: the per-device
//   eligibility evaluations (`LilaDeviceReport`), the live access
//   verdict (`GestaltManager.liveAccessVerdict`), the signed
//   entitlements read from the running executable
//   (`GXEntitlementsReader` / `HomeTokenCertSnapshot.classify`),
//   the hotd0g token verdict (`HomeTokenStatus.verdict`) and the
//   signed App Group list. Nothing here re-reads or re-guesses.
// - A feature no real signal covers resolves to `.undetermined`
//   with a static note — never to a fabricated verdict. A static
//   classification that already exists in code (the unified card's
//   page sets in `FeatureCardDetailBuilder`) may ground an
//   annotation, and the annotation says so through its reason.
// - Recommendation reasons are specific and sourced: the
//   evaluator's own reason, a capability's `effectHint`, or a
//   limit the feature's own code already states. No reason is
//   written without a source in this repository.
import Foundation

/// Availability of one feature on this device, as annotated.
enum FeatureCapabilityAvailability: String, CaseIterable, Equatable, Sendable {
    /// A real signal says the feature can be used on this device.
    case available
    /// A real signal says the feature cannot be used on this
    /// device (unsupported scope, blocked channel, missing
    /// entitlement, or still in development).
    case unavailable
    /// Usable, but the feature itself is experimental: a caution
    /// capability, a hotd0g-channel module a future iOS update can
    /// patch away, or an effect that still needs on-device
    /// observation.
    case experimental
    /// 未能自动判定 — no real signal covers this feature yet.
    case undetermined

    var title: String {
        switch self {
        case .available: return LilaCopy.localized("可用", "Available")
        case .unavailable: return LilaCopy.localized("不可用", "Unavailable")
        case .experimental: return LilaCopy.localized("实验", "Experimental")
        case .undetermined: return LilaCopy.localized("未能自动判定", "Not automatically determined")
        }
    }
}

/// Whether the annotation recommends enabling the feature.
enum FeatureCapabilityRecommendation: String, CaseIterable, Equatable, Sendable {
    case recommended
    case notRecommended
    case asNeeded
    /// 未能自动判定 — no grounded recommendation exists.
    case undetermined

    var title: String {
        switch self {
        case .recommended: return LilaCopy.localized("建议开启", "Recommended")
        case .notRecommended: return LilaCopy.localized("不建议开启", "Not recommended")
        case .asNeeded: return LilaCopy.localized("按需开启", "Enable as needed")
        case .undetermined: return LilaCopy.localized("未能自动判定", "Not automatically determined")
        }
    }
}

/// One prerequisite of a feature. `satisfied` is the REAL state:
/// `true` / `false` when a reading decided it, `nil` when no
/// reading has covered it yet — nil is shown as 未能自动判定,
/// never as satisfied.
struct FeatureCapabilityPrerequisite: Equatable, Sendable {
    let title: String
    let satisfied: Bool?

    var stateTitle: String {
        switch satisfied {
        case true: return LilaCopy.localized("已满足", "Met")
        case false: return LilaCopy.localized("未满足", "Not met")
        case nil: return LilaCopy.localized("未能自动判定", "Not automatically determined")
        }
    }
}

/// The annotation for one feature: availability, prerequisites,
/// recommendation + reason, and the evidence the judgement rests
/// on (what was actually read). `staticNote` carries the static
/// explanation shown when the availability is undetermined.
struct FeatureCapabilityAnnotation: Equatable, Sendable {
    let featureID: String
    let availability: FeatureCapabilityAvailability
    let prerequisites: [FeatureCapabilityPrerequisite]
    let recommendation: FeatureCapabilityRecommendation
    let recommendationReason: String
    let evidence: [String]
    let staticNote: String?

    /// Whether any real signal (or an existing in-code static
    /// classification) grounded this annotation. Directory rows
    /// show a badge only for determined annotations; undetermined
    /// rows stay bare instead of claiming a state.
    var isDetermined: Bool { availability != .undetermined }

    /// One short line for directory rows: badge + recommendation,
    /// for example "可用 · 建议开启". `nil` when undetermined.
    var shortLine: String? {
        guard isDetermined else { return nil }
        return availability.title + " · " + recommendation.title
    }
}

/// The real readings an annotation may rest on. Every field is
/// optional: a field nobody read stays `nil`, and the resolver
/// treats `nil` as "cannot judge", never as a default value.
/// Built by the view layer (`FeatureCapabilitySignals.live`) from
/// the existing readers; the resolver itself reads nothing.
struct FeatureCapabilitySignals: Equatable, Sendable {
    /// Per-feature eligibility evaluations from the device report
    /// (`LilaDeviceReport.evaluations`), keyed by feature id.
    var evaluations: [String: LilaFeatureEvaluation] = [:]
    /// Whether a device document was read at all (a report
    /// exists). Without a read, preset annotations stay
    /// undetermined.
    var deviceRead = false
    /// Device facts from the report profile, for evidence lines.
    var productType: String? = nil
    var osVersion: String? = nil
    /// `GestaltManager.liveAccessVerdict`: the live MobileGestalt
    /// access route's merged verdict (`true` verified working,
    /// `false` blocked, `nil` not checked yet).
    var liveAccessAvailable: Bool? = nil
    /// Signed-entitlement facts read from the running executable
    /// (`HomeTokenCertSnapshot.classify`): the packet-tunnel
    /// Network Extension value, Siri, HealthKit.
    var packetTunnelEntitlement: Bool? = nil
    var siriEntitlement: Bool? = nil
    var healthKitEntitlement: Bool? = nil
    /// `HomeTokenStatus.isHealthy` for the CURRENT token state
    /// (not-needed / usable → true; not-imported / stale → false;
    /// unchecked → nil). The hotd0g channel's real gate.
    var hotd0gTokenUsable: Bool? = nil
    /// How many App Groups the running build is actually signed
    /// with (`GXEntitlementsReader.signedAppGroups()`), or `nil`
    /// when unread.
    var signedAppGroupCount: Int? = nil

    static let empty = FeatureCapabilitySignals()
}

/// Resolves the annotation for any feature id — catalog preset,
/// catalog page, or Aurora registry entry. Pure: every input is
/// injected through `signals`, so the whole model is testable
/// without a device.
///
/// Resolution order (first match wins):
/// 1. Registry status `.inDevelopment` / `.incompatible`.
/// 2. A preset with a real eligibility evaluation.
/// 3. The packet-tunnel rule for the Network Hub (entitlement
///    read; the hub's own code states the free-signing limit).
/// 4. The HealthKit rule for the Health Center (entitlement
///    read; the center's gate treats unreadable like absent).
/// 5. The custom-resolution note (the per-size verdict lives in
///    `ResolutionGuard` on the page itself — no global signal
///    exists, so this stays undetermined with that note).
/// 6. The high-refresh note (the page's own code states the
///    adaptive-rate limit).
/// 7. The hotd0g-channel pages (the unified card's
///    `needsDeviceConditionPageIDs` set), gated on the token
///    verdict.
/// 8. The unified card's static page classification (preview-only
///    and read-only pages).
/// 9. Fallback: undetermined, with the feature's own description
///    as the static note.
enum FeatureCapabilityAnnotationResolver {
    static func annotation(
        featureID: String,
        signals: FeatureCapabilitySignals,
        registryStatus: LilaFeatureStatus? = nil,
        staticNote: String? = nil
    ) -> FeatureCapabilityAnnotation {
        let id = LilaFeatureRegistry.canonicalID(featureID)
        let item = FeatureCatalog.allItems.first { $0.id == id }
        let fallbackNote = staticNote ?? item?.chineseDescription
        let evidence = deviceEvidence(signals)

        func make(_ availability: FeatureCapabilityAvailability,
                  prerequisites: [FeatureCapabilityPrerequisite] = [],
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String,
                  note: String? = nil) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: prerequisites, recommendation: recommendation,
                recommendationReason: reason, evidence: evidence,
                staticNote: note ?? fallbackNote)
        }

        // 1. Registry status: an in-development or incompatible
        // entry is unavailable by the registry's own declaration.
        if registryStatus == .inDevelopment {
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("该功能仍在开发中，尚未提供。",
                                                   "This feature is still in development and is not offered yet."))
        }
        if registryStatus == .incompatible {
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("注册表已将该功能标记为与本机不兼容。",
                                                   "The registry marks this feature incompatible with this device."))
        }

        // 2. Presets: the evaluator's real per-device verdict.
        if item?.kind == .preset, let evaluation = signals.evaluations[id] {
            return presetAnnotation(id: id, evaluation: evaluation,
                                    signals: signals, evidence: evidence,
                                    fallbackNote: fallbackNote)
        }
        if item?.kind == .preset {
            // A preset the report does not evaluate (the model
            // number entry and group entries): no real signal.
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：本机报告没有这一项的资格判定，进入预设页查看。",
                                                   "Not automatically determined: the device report has no eligibility verdict for this entry; see the preset page."))
        }

        // 3. Network Hub: the built-in VPN needs the packet-tunnel
        // entitlement in BOTH the app and the tunnel extension.
        // The hub's own page states a free Apple ID (Personal
        // Team) has no such entitlement and cannot start it.
        if id == "extra.networkHub" {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("packet-tunnel 签名权限", "packet-tunnel entitlement"),
                satisfied: signals.packetTunnelEntitlement)
            switch signals.packetTunnelEntitlement {
            case true:
                return make(.available, prerequisites: [prereq], recommendation: .asNeeded,
                            reason: LilaCopy.localized("签名实读包含 packet-tunnel 权限，可按需连接；节点与订阅的导入管理不依赖此权限。",
                                                       "The signed entitlements include packet-tunnel, so connecting is possible as needed; importing and managing nodes never needed it."))
            case false:
                return make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                            reason: LilaCopy.localized("签名实读不含 packet-tunnel 权限，无法在本机建立 VPN 连接；免费 Apple ID（Personal Team）没有该权限（网络页原文）。节点与订阅仍可导入和管理。",
                                                       "The signed entitlements have no packet-tunnel value, so no VPN connection can start here; a free Apple ID (Personal Team) has no such entitlement (per the Network Hub page). Nodes and subscriptions can still be imported and managed."))
            case nil:
                return make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：尚未实读本机签名权限，进入网络页会给出明确结论。",
                                                       "Not automatically determined: the signed entitlements have not been read yet; the Network Hub page states the verdict explicitly."))
            }
        }

        // 4. Health Center: gated on the HealthKit entitlement;
        // its own reader treats an unreadable value exactly like
        // an absent one at the gate.
        if id == "page.healthCenter" {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("HealthKit 签名权限", "HealthKit entitlement"),
                satisfied: signals.healthKitEntitlement)
            switch signals.healthKitEntitlement {
            case true:
                return make(.available, prerequisites: [prereq], recommendation: .asNeeded,
                            reason: LilaCopy.localized("签名实读包含 HealthKit 权限，可按需查看健康数据；手表端数据仍受签名限制。",
                                                       "The signed entitlements include HealthKit, so health data can be read as needed; Watch-side data stays limited by signing."))
            case false:
                return make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                            reason: LilaCopy.localized("签名实读不含 HealthKit 权限（或无法读取，健康中心按缺失处理），健康数据读取不可用。",
                                                       "The signed entitlements have no HealthKit value (or it is unreadable, which the Health Center treats as absent), so health data cannot be read."))
            case nil:
                return make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：尚未实读本机签名权限。",
                                                       "Not automatically determined: the signed entitlements have not been read yet."))
            }
        }

        // 5. Custom resolution: `ResolutionGuard` decides per
        // target size against the native size ON the page (beyond
        // native, or too far off the native aspect, is refused).
        // No app-wide signal carries that verdict.
        if id == "page.customResolution" {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("hotd0g 通道令牌", "hotd0g channel token"),
                satisfied: signals.hotd0gTokenUsable)
            return make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：是否可用取决于页面内按本机原生分辨率的守卫判定（超原生或比例偏差过大直接拒绝）。",
                                                   "Not automatically determined: usability is decided on the page by the guard against the native resolution (beyond-native sizes and large aspect deviations are refused)."))
        }

        // 6. Global high refresh: the page's own code states it
        // does not lock 120 fps — the system still adapts.
        if id == "page.globalRefresh" {
            return make(.experimental, recommendation: .asNeeded,
                        reason: LilaCopy.localized("可按需开启三档高刷模式；不保证固定 120 帧，实际刷新率仍由系统自适应决定（高刷页原文）。",
                                                   "The three high-refresh modes can be enabled as needed; 120 fps is not locked — the system still adapts the rate (per the Global Refresh page)."))
        }

        // 7. hotd0g-channel pages (Facet module, Duo, preference
        // pages, app glass, liquid-glass customization): the
        // unified card already files them under "needs a device
        // condition" — the hotd0g access channel, which a future
        // iOS update can patch away. The real gate available
        // app-wide is the token verdict.
        if FeatureCardDetailBuilder.needsDeviceConditionPageIDs.contains(id) {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("hotd0g 通道令牌", "hotd0g channel token"),
                satisfied: signals.hotd0gTokenUsable)
            let experimental = id.hasPrefix("page.facet")
                || id == "page.duoAdaptation"
                || id == "page.appGlass"
                || id == "page.liquidGlassCustom"
            switch signals.hotd0gTokenUsable {
            case true:
                return make(experimental ? .experimental : .available,
                            prerequisites: [prereq], recommendation: .asNeeded,
                            reason: experimental
                                ? LilaCopy.localized("令牌实读可用，通道已具备；该模块属实验性质，效果以真机观察为准，系统更新可能令通道失效。",
                                                     "The token reads usable, so the channel is in place; this module is experimental, its effect is confirmed on device, and an iOS update can patch the channel away.")
                                : LilaCopy.localized("令牌实读可用，通道已具备，可按需使用；写入后按页面说明回读校验。",
                                                     "The token reads usable, so the channel is in place; writes are verified by read-back as the page describes."))
            case false:
                return make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                            reason: LilaCopy.localized("令牌实读未导入或已失效，hotd0g 通道不可用，开启不会生效；先在签名体检导入或重新生成令牌。",
                                                       "The token reads not-imported or stale, so the hotd0g channel is unavailable and enabling would not take effect; import or regenerate the token from the signing check first."))
            case nil:
                return make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：尚未实读令牌状态。",
                                                       "Not automatically determined: the token state has not been read yet."),
                            note: L("Needs the hotd0g access channel; if this iOS version has patched it, the page explains why it is unavailable."))
            }
        }

        // 8. The unified card's static page classification:
        // preview-only pages never write anything; pages outside
        // every writing set are read-only.
        if FeatureCardDetailBuilder.previewOnlyPageIDs.contains(id) {
            return make(.available, recommendation: .asNeeded,
                        reason: LilaCopy.localized("仅预览与导出，不修改系统，可按需使用。",
                                                   "Preview and export only — nothing on the system is changed, so it is safe to use as needed."))
        }
        if item?.kind == .page,
           !FeatureCardDetailBuilder.systemWritingPageIDs.contains(id) {
            return make(.available, recommendation: .asNeeded,
                        reason: LilaCopy.localized("该页面不写入系统配置（统一功能卡的静态分类），可按需使用。",
                                                   "This page does not write system configuration (the unified card's static classification), so it can be used as needed."))
        }

        // Registry-only entries with a grounded static note.
        if id == "extra.nodeSubscription" {
            return make(.available, recommendation: .asNeeded,
                        reason: LilaCopy.localized("仅导入与管理订阅和节点，不建立隧道连接，不依赖 packet-tunnel 权限。",
                                                   "Importing and managing subscriptions and nodes only — no tunnel is started and no packet-tunnel entitlement is needed."))
        }
        if id == "home.signing" {
            return make(.undetermined,
                        prerequisites: [FeatureCapabilityPrerequisite(
                            title: LilaCopy.localized("签名材料（证书与描述文件）", "Signing material (certificate and profiles)"),
                            satisfied: nil)],
                        recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：签名能力以签名页的实时概览为准（证书、描述文件与权限逐项实读）。",
                                                   "Not automatically determined: signing ability is whatever the Signing page's live overview reads — certificate, profiles and entitlements, item by item."))
        }
        if id == "dash.unlock" {
            return make(.undetermined,
                        prerequisites: [
                            FeatureCapabilityPrerequisite(
                                title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
                                satisfied: signals.liveAccessAvailable),
                            FeatureCapabilityPrerequisite(
                                title: LilaCopy.localized("签名 App Group", "Signed App Group"),
                                satisfied: signals.signedAppGroupCount.map { $0 > 0 }),
                        ],
                        recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：逐项预设的判定在功能目录中按本机报告逐项给出，此处不汇总猜测。",
                                                   "Not automatically determined: each preset's verdict is given per item in the feature catalog from the device report; nothing is aggregated or guessed here."))
        }
        if id == "classic.fields" {
            return make(.undetermined,
                        prerequisites: [FeatureCapabilityPrerequisite(
                            title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
                            satisfied: signals.liveAccessAvailable)],
                        recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：逐键判定按机型与系统范围、实时值和哨兵状态在 MG 控制页逐键给出（MGKeyCompatibility）。",
                                                   "Not automatically determined: per-key verdicts are given on the MG Control page from model/iOS scope, live values and the sentinel state (MGKeyCompatibility)."))
        }

        // 9. Fallback: no real signal and no grounded static
        // classification covers this feature.
        return make(.undetermined, recommendation: .undetermined,
                    reason: LilaCopy.localized("未能自动判定：暂无真实信号覆盖此功能，按页面说明按需使用。",
                                               "Not automatically determined: no real signal covers this feature yet; follow the page's own description."))
    }

    // MARK: - Presets

    private static func presetAnnotation(
        id: String, evaluation: LilaFeatureEvaluation,
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        let channelPrereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
            satisfied: signals.liveAccessAvailable)
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: [channelPrereq], recommendation: recommendation,
                recommendationReason: reason, evidence: evidence,
                staticNote: fallbackNote)
        }

        // The live verdict outranks the snapshot evaluation for
        // anything that stages into the MobileGestalt cache: when
        // the live route is blocked, staging cannot take effect
        // on this device right now.
        if signals.liveAccessAvailable == false {
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("核心通道实时检查未通过：当前设备上实时访问被阻断，写入不会生效（GestaltManager 实时判定）。",
                                                   "The live access check failed: live access is blocked on this device, so a staged write would not take effect (GestaltManager's live verdict)."))
        }

        let caution = Capability.all.first { $0.id == id }?.caution ?? false
        let hint = Capability.all.first { $0.id == id }?.effectHint
        switch evaluation.eligibility {
        case .nativeSupported:
            return make(.available, recommendation: .notRecommended,
                        reason: LilaCopy.localized("设备已原生支持，无需重复修改：",
                                                   "The device already supports this natively — no duplicate modification: ") + evaluation.reason)
        case .alreadyConfigured:
            return make(caution ? .experimental : .available, recommendation: .asNeeded,
                        reason: LilaCopy.localized("已在本机配置，无需重复操作：",
                                                   "Already configured on this device — nothing to redo: ") + evaluation.reason)
        case .eligibleToEnable:
            if caution {
                return make(.experimental, recommendation: .asNeeded,
                            reason: hint ?? evaluation.reason)
            }
            return make(.available, recommendation: .recommended,
                        reason: evaluation.reason)
        case .unsupported, .conflict:
            return make(.unavailable, recommendation: .notRecommended,
                        reason: evaluation.reason)
        case .unknown:
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：",
                                                   "Not automatically determined: ") + evaluation.reason)
        }
    }

    // MARK: - Evidence

    /// What was actually read, for the annotation's evidence
    /// line. Absent readings are absent — never placeholders.
    private static func deviceEvidence(_ signals: FeatureCapabilitySignals) -> [String] {
        var evidence: [String] = []
        if let productType = signals.productType {
            evidence.append(LilaCopy.localized("机型 ", "Model ") + productType)
        }
        if let osVersion = signals.osVersion {
            evidence.append("iOS " + osVersion)
        }
        if signals.deviceRead {
            evidence.append(LilaCopy.localized("设备报告已读取", "Device report read"))
        }
        if let live = signals.liveAccessAvailable {
            evidence.append(live
                ? LilaCopy.localized("实时访问已验证", "Live access verified")
                : LilaCopy.localized("实时访问被阻断", "Live access blocked"))
        }
        if let groups = signals.signedAppGroupCount {
            evidence.append(LilaCopy.localized("签名 App Group ", "Signed App Groups ") + "\(groups)")
        }
        return evidence
    }

    /// Annotations for every registered feature, in registry
    /// order — the coverage entry point: every registry id
    /// resolves, determined or honestly undetermined.
    static func annotations(
        for features: [LilaFeature], signals: FeatureCapabilitySignals
    ) -> [FeatureCapabilityAnnotation] {
        features.map {
            annotation(featureID: $0.id, signals: signals,
                       registryStatus: $0.status, staticNote: $0.compatibility ?? $0.summary)
        }
    }
}
