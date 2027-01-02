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
    /// Regulatory model number from the report profile
    /// (`DeviceProfile.modelNumber`), for the eSIM wizard's
    /// A3718 model verdict. `nil` when unread.
    var modelNumber: String? = nil
    /// The version sentinel for the report profile's OS build
    /// (`VersionSentinel.state(forBuild:)` over
    /// `DeviceProfile.osBuild`). The eSIM annotation pairs this
    /// with the live-access lease — the wizard's own dual
    /// condition — instead of any static classification.
    var esimSentinel: VersionSentinelState? = nil
    /// The same build sentinel, read for the file-channel
    /// surfaces (app glass, splash lock, PosterBoard): past
    /// build 24C5049d (iOS 27.3 beta 2) the worse_query
    /// cross-app container line is blocked, and those pages'
    /// annotations must say so instead of leaving the fact to
    /// the page interior. `nil` when no device report has been
    /// read yet.
    var fileChannelSentinel: VersionSentinelState? = nil
    /// Cloud backup readings, from the backup layer's own
    /// stored state (no network probe is opened for a badge):
    /// whether the running signature is inside the cloud
    /// service's scope (our own certificate lines only), whether
    /// a binding token is stored on this device, the version of
    /// the newest upload the server confirmed by read-back
    /// (the digest-matched `confirm(...)` record — the only
    /// state that counts as verified), and whether an upload is
    /// still waiting for that read-back. `nil` = not read.
    var cloudBackupScopeOurs: Bool? = nil
    var cloudBackupBound: Bool? = nil
    var cloudBackupConfirmedVersion: Int? = nil
    var cloudBackupUploadPending: Bool? = nil
    /// DVT loopback pairing readings: whether a pairing record
    /// exists in the pairing store (`DVTPairingStore`, the
    /// durable fact — a record only lands after a completed
    /// pairing), whether the selected tunnel route is the
    /// built-in loopback at all (the only route pairing gates),
    /// and the live view model's verify outcome for this
    /// process when the support centre could read it
    /// (`nil` = no live reading, e.g. a detail-card build).
    var dvtPairingRecordPresent: Bool? = nil
    var dvtPairingApplicable: Bool? = nil
    var dvtPairingOutcome: DVTPairingOutcome? = nil
    /// The device language exactly as the eligibility
    /// self-check reads it (`Locale.preferredLanguages.first`).
    /// Caps AI aggregation: while it is not
    /// `R2EligibilityCheck.requiredDeviceLanguage`, no AI
    /// aggregate may claim ready/available.
    var deviceLanguage: String? = nil
    /// The signing-material verdict derived from the overview
    /// `FeatureSupportCenter` already subscribes to
    /// (`SigningCenter.$overview`), derived by
    /// `signingMaterial(overview:stale:now:)`. `nil` usable
    /// means the overview could not judge (stale or unread).
    var signingMaterialUsable: Bool? = nil
    /// Why the signing material cannot sign, when
    /// `signingMaterialUsable == false`.
    var signingMaterialBlocker: String? = nil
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
    /// The measured signing method of the running build, from
    /// the same classify snapshot the entitlement facts above
    /// come from (`HomeTokenCertSnapshot.method`). `nil` when
    /// no snapshot has been classified.
    var signingMethod: HomeSigningMethod? = nil
    /// Whether the running bundle actually contains the
    /// packet-tunnel extension component — the Free/Full
    /// package-variant fact in `SigningPolicy.variant` terms
    /// (a Free package's component set has no tunnel
    /// extension). `nil` when the bundle's PlugIns could not
    /// be listed.
    var tunnelComponentBundled: Bool? = nil
    /// `HomeTokenStatus.isHealthy` for the CURRENT token state
    /// (not-needed / usable → true; not-imported / stale → false;
    /// unchecked → nil). The token channel's real gate.
    var hotd0gTokenUsable: Bool? = nil
    /// How many App Groups the running build is actually signed
    /// with (`GXEntitlementsReader.signedAppGroups()`), or `nil`
    /// when unread.
    var signedAppGroupCount: Int? = nil
    /// The Beautify Centre probe's measured channel verdicts,
    /// fed into the support centre by the Beautify page after
    /// its probe (the Facet grant and the container listing —
    /// the same routes `BeautifyEvaluator` consults, measured
    /// by `BeautifyProber`). They reach the resolver as inputs
    /// so the measured verdicts land in the ONE support state
    /// every surface reads, instead of the Beautify page
    /// badging its rows from a second, page-local judge.
    /// `nil` = the probe has not run (or has not been fed in).
    var beautifyFacetAccessAvailable: Bool? = nil
    var beautifyContainerAccessAvailable: Bool? = nil

    static let empty = FeatureCapabilitySignals()

    /// Derives the signing-material verdict from one measured
    /// overview — the same material facts
    /// `SigningOverview.manualInstallBlocker` gates signing on
    /// (material saved, certificate readable and unexpired,
    /// profiles readable and present or refreshable through a
    /// signed-in Apple ID). A stale overview judges nothing:
    /// its facts may no longer describe the saved material.
    static func signingMaterial(
        overview: SigningOverview, stale: Bool, now: Date = Date()
    ) -> (usable: Bool?, blocker: String?) {
        if stale { return (nil, nil) }
        if !overview.materialSaved {
            return (false, LilaCopy.localized(
                "尚未导入签名材料（证书与描述文件），先在签名页导入并验证保存。",
                "No signing material (certificate and profiles) has been imported yet; import and validate it on the Signing page first."))
        }
        if overview.certificateUnreadable {
            return (false, LilaCopy.localized(
                "已保存的证书读取失败，请重新验证证书和密码。",
                "The saved certificate cannot be read; re-validate the certificate and password."))
        }
        guard let expiry = overview.certificateExpiry else {
            return (false, LilaCopy.localized(
                "证书有效期未读到，请先导入证书和描述文件并验证保存。",
                "The certificate expiry could not be read; import the certificate and profiles and validate them first."))
        }
        if expiry <= now {
            return (false, LilaCopy.localized(
                "签名证书已过期，请先更换。",
                "The signing certificate has expired; replace it first."))
        }
        if overview.profileUnreadableCount > 0 {
            return (false, LilaCopy.localized(
                "有已保存的描述文件读取失败，请检查签名资料后重试。",
                "A saved profile cannot be read; check the signing material and retry."))
        }
        if overview.profileCount == 0 && overview.appleIDUsername == nil {
            return (false, LilaCopy.localized(
                "没有可用的描述文件，也没有可刷新描述文件的 Apple ID 账号。",
                "No usable profile is saved and no Apple ID account is available to refresh one."))
        }
        return (true, nil)
    }
}

/// The DVT pairing verify outcome for this process, as the
/// shared location view model reports it: a verify passed
/// (`pairingConfirmedAt` set), or a verify that actually ran
/// and failed (the 6.4.12 failure shape — probe fine,
/// handshake refused). Anything else (never checked, tunnel
/// not up yet, probe never connected) is no outcome at all
/// and stays `nil` in the signals, never a guessed failure.
enum DVTPairingOutcome: Equatable, Sendable {
    case verified
    case checkedFailed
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
/// 7. Virtual location (before the token-channel rule below,
///    which also lists it): the packet-tunnel entitlement plus
///    the loopback pairing verdict — record, applicability and
///    this process's verify outcome.
/// 8. The hotd0g-channel pages (the unified card's
///    `needsDeviceConditionPageIDs` set), gated on the token
///    verdict; the app-glass entry additionally consumes the
///    file-channel sentinel, which hard-blocks its channel
///    from iOS 27.3 beta 2 builds on.
/// 9. Measured special pages and aggregates: the eSIM wizard
///    (model verdict + sentinel/lease dual condition, shared
///    with the wizard's own self-check), the beautify centre
///    (an aggregate page judged per item inside the page), the
///    signing entry (the subscribed overview's material
///    verdict), the kernel lab (undetermined here — its own
///    session gives the live verdict), the splash lock and
///    PosterBoard (sentinel-driven, matching their pages' own
///    build gates), cloud backup (binding + server-confirmed
///    read-back state), and the aggregate entries
///    (`dash.aiOnly`, `dash.unlock`, `extra.modelSpoof`),
///    whose verdicts are aggregated from their members' real
///    evaluations.
/// 10. The unified card's static page classification (preview-only
///    and read-only pages).
/// 11. Fallback: undetermined, with the feature's own description
///    as the static note.
enum FeatureCapabilityAnnotationResolver {
    static func annotation(
        featureID: String,
        signals: FeatureCapabilitySignals,
        registryStatus: LilaFeatureStatus? = nil,
        staticNote: String? = nil
    ) -> FeatureCapabilityAnnotation {
        let id = LilaFeatureRegistry.canonicalID(featureID)
        let item = FeatureCatalog.lookup(id)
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
                title: LilaCopy.localized("令牌通道令牌", "token channel"),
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

        // 7. Virtual location: two real gates, neither of them
        // the token verdict the generic rule below would apply.
        // The tunnel entitlement decides whether any tunnel
        // route exists; on the built-in loopback route the
        // pairing verdict decides the rest — a stored record
        // (only a completed pairing writes one), and this
        // process's verify outcome when the support centre read
        // the shared view model. A pairing failure used to be
        // invisible here: the badge claimed availability from
        // the entitlement alone while the handshake was refused
        // on the page (the 6.4.11 report).
        if id == "page.dvtLocation" {
            return dvtLocationAnnotation(signals: signals, evidence: evidence,
                                         fallbackNote: fallbackNote)
        }

        // 8. hotd0g-channel pages (Facet module, Duo, preference
        // pages, app glass, liquid-glass customization): the
        // unified card already files them under "needs a device
        // condition" — the token access channel, which a future
        // iOS update can patch away. The real gate available
        // app-wide is the token verdict.
        if FeatureCardDetailBuilder.needsDeviceConditionPageIDs.contains(id) {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("令牌通道令牌", "token channel"),
                satisfied: signals.hotd0gTokenUsable)
            let experimental = id.hasPrefix("page.facet")
                || id == "page.duoAdaptation"
                || id == "page.appGlass"
                || id == "page.liquidGlassCustom"
            let base: FeatureCapabilityAnnotation
            switch signals.hotd0gTokenUsable {
            case true:
                base = make(experimental ? .experimental : .available,
                            prerequisites: [prereq], recommendation: .asNeeded,
                            reason: experimental
                                ? LilaCopy.localized("令牌实读可用，通道已具备；该模块属实验性质，效果以真机观察为准，系统更新可能令通道失效。",
                                                     "The token reads usable, so the channel is in place; this module is experimental, its effect is confirmed on device, and an iOS update can patch the channel away.")
                                : LilaCopy.localized("令牌实读可用，通道已具备，可按需使用；写入后按页面说明回读校验。",
                                                     "The token reads usable, so the channel is in place; writes are verified by read-back as the page describes."))
            case false:
                base = make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                            reason: LilaCopy.localized("令牌实读未导入或已失效，令牌通道不可用，开启不会生效；先在签名体检导入或重新生成令牌。",
                                                       "The token reads not-imported or stale, so the token channel is unavailable and enabling would not take effect; import or regenerate the token from the signing check first."))
            case nil:
                base = make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：尚未实读令牌状态。",
                                                       "Not automatically determined: the token state has not been read yet."),
                            note: L("Needs the token access channel; if this iOS version has patched it, the page explains why it is unavailable."))
            }
            // App glass additionally rides the file channel
            // (the file-channel-window hard line is registered
            // on it): from build 24C5049d (iOS 27.3 beta 2) the
            // system blocks that channel outright — the W6
            // browser/statistics code hard-stops there — so a
            // token-only verdict would keep showing
            // "experimental" on builds where the page itself
            // can only show an empty, unreachable list. The
            // sentinel verdict overlays the token verdict.
            var resolved = base
            if id == "page.appGlass", let sentinel = signals.fileChannelSentinel {
                resolved = appGlassAnnotation(base: base, sentinel: sentinel,
                                              evidence: evidence, fallbackNote: fallbackNote)
            }
            // The Beautify probe's own Facet measurement joins
            // last: a measured-failing grant overrides a softer
            // verdict, and a measured-working grant settles an
            // otherwise undetermined one — the measurement is
            // the same route every Facet page gates on.
            return facetMeasuredOverlay(resolved,
                                        measured: signals.beautifyFacetAccessAvailable,
                                        experimental: experimental,
                                        evidence: evidence, fallbackNote: fallbackNote)
        }

        // 9a. eSIM wizard: NEVER the static page classification.
        // Its real verdict is the wizard's own dual condition —
        // the model verdict (A3718) plus `writeBlocked`
        // (sentinel-gated build AND no live lease) from
        // `ESIMWizardEligibility`, built here from the same
        // readings the wizard page builds it from.
        if id == "page.esimWizard" {
            return esimAnnotation(signals: signals, evidence: evidence,
                                  fallbackNote: fallbackNote)
        }

        // 9b. Beautify centre: an aggregate page whose children
        // (glass, status bar, wallpapers, …) DO write system
        // configuration, so the static "does not write" reason
        // would be false. Its availability is judged per item
        // by the page's own on-open check; no app-wide signal
        // aggregates those, so this stays honestly undetermined.
        if id == "page.beautify" {
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("聚合页：可用性以美化中心页内逐项自检为准——其下属玻璃、状态栏、壁纸等子项均写入系统配置，打开页面时会逐项检测本机状态，此处不做静态判定。",
                                                   "Aggregate page: availability follows the Beautify Centre's own per-item check — its glass, status-bar and wallpaper children all write system configuration and are checked on this device when the page opens; no static verdict is given here."))
        }

        // 9c. Aggregate entries: aggregate the members' real
        // per-item evaluations instead of never judging.
        if id == "dash.aiOnly" || id == "extra.modelSpoof" {
            // Model spoofing's measured surface is the Apple
            // Intelligence page's identity staging — the same
            // AI member set as `dash.aiOnly`.
            if let aggregate = aggregateAnnotation(
                id: id, memberIDs: ChinaUnlock.aiCapabilityIDs,
                applyLanguageCap: true,
                signals: signals, evidence: evidence, fallbackNote: fallbackNote) {
                return aggregate
            }
            return make(.undetermined, recommendation: .undetermined,
                        reason: Self.unverifiedAggregationReason)
        }
        if id == "dash.unlock" {
            let memberIDs = [FeatureEligibilityEvaluator.regionCodeFeatureID,
                             FeatureEligibilityEvaluator.esimFeatureID]
                + ChinaUnlock.aiCapabilityIDs
            if let aggregate = aggregateAnnotation(
                id: id, memberIDs: memberIDs,
                applyLanguageCap: true,
                signals: signals, evidence: evidence, fallbackNote: fallbackNote) {
                return aggregate
            }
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
                        reason: Self.unverifiedAggregationReason)
        }

        // 9d. Signing: consume the overview signal the support
        // centre already subscribes to (derived in
        // `FeatureCapabilitySignals.signingMaterial`).
        if id == "home.signing" {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("签名材料（证书与描述文件）", "Signing material (certificate and profiles)"),
                satisfied: signals.signingMaterialUsable)
            switch signals.signingMaterialUsable {
            case true:
                return make(.available, prerequisites: [prereq], recommendation: .asNeeded,
                            reason: LilaCopy.localized("签名概览实测：证书未过期且有可用描述文件（或可经已登录的 Apple ID 刷新），可按需签名。",
                                                       "The signing overview reads a live certificate with a usable profile (or an Apple ID that can refresh one), so signing is available as needed."))
            case false:
                return make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                            reason: signals.signingMaterialBlocker
                                ?? LilaCopy.localized("签名材料存在阻断，见签名页概览。",
                                                      "The signing material is blocked; see the Signing page overview."))
            case nil:
                return make(.undetermined, prerequisites: [prereq], recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：签名概览尚未成功读取（或已过期），以签名页的实时概览为准。",
                                                       "Not automatically determined: the signing overview has not been read successfully (or is stale); the Signing page's live overview decides."))
            }
        }

        // 9e. Kernel lab: the channel's own gate lives in
        // KernelSession (the system window plus the live
        // session state), and the badge layer resolves this
        // entry from the hard-line registry — the annotation
        // must not pre-empt either with the static page
        // classification below, so it stays undetermined and
        // carries the hard line's own statement as its note.
        if id == "page.kernelLab" {
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：内核通道的开启判定由实验页内的会话按本机系统范围实时给出，此处不预判。",
                                                   "Not automatically determined: the kernel channel's verdict is given live by the session on the lab page from this device's system range; no verdict is pre-judged here."),
                        note: CapabilityHardLines.line(forFeature: id)?.statement ?? fallbackNote)
        }

        // 9f. Splash lock: a WRITING page (it locks other apps'
        // splash-ad cache folders), so the static "does not
        // write" classification below would be false for it.
        // Its real verdict is the page's own build gate: the
        // sentinel plus the two channels it tries in order
        // (container lease, then hotd0g) — the page never
        // pre-refuses, it measures. The annotation mirrors
        // exactly that: window open → available (the page
        // verifies every lock by read-back); lease blocked →
        // experimental, because the hotd0g attempt is still
        // real but its outcome is only known on the page.
        if id == "page.adLock" {
            return sentinelChannelAnnotation(
                featureID: id, signals: signals, evidence: evidence,
                fallbackNote: fallbackNote,
                openReason: LilaCopy.localized("本机构建在容器通道窗口内（iOS 27.3 beta 1 及之前的构建）：开屏锁会依次实试本地写入、容器租约与令牌通道，每次锁定都回读校验（与开屏锁页内口径同一判定）。",
                                               "This build is inside the container-channel window (builds through iOS 27.3 beta 1): the splash lock tries local writes, the container lease and the token channel in order and verifies every lock by read-back (the same verdict as the Splash Lock page itself)."),
                blockedReason: LilaCopy.localized("本机构建已封堵容器租约通道（构建 24C5049d 起，即 iOS 27.3 beta 2 及之后），只剩令牌通道可在页内实试；锁不锁得住以页内实试与回读结果为准，哨兵本身不预先拒绝（与开屏锁页内口径同一判定）。",
                                                  "This build blocks the container-lease channel (from build 24C5049d, iOS 27.3 beta 2 and later); only the token channel remains, tried for real on the page. Whether a lock holds follows the page's own attempt and read-back — the sentinel never pre-refuses (the same verdict as the Splash Lock page itself)."))
        }

        // 9g. PosterBoard: the page that actually writes the
        // system wallpaper library (the posterboard-write-window
        // hard line is registered on THIS page; the wallpaper
        // studio is preview-only and keeps the preview verdict
        // below). Same sentinel discipline as the splash lock:
        // the store probes the wallpaper container for real on
        // the page, so a blocked build is experimental — never
        // a static "does not write" claim.
        if id == "page.posterBoard" {
            return sentinelChannelAnnotation(
                featureID: id, signals: signals, evidence: evidence,
                fallbackNote: fallbackNote,
                openReason: LilaCopy.localized("本机构建在壁纸写入窗口内（iOS 26.0 至 27.3 beta 1 构建）：页内探测到系统壁纸容器后即可把壁纸包写入系统壁纸库，装入的壁纸可全部移除（与系统壁纸库页内口径同一判定）。",
                                               "This build is inside the PosterBoard write window (iOS 26.0 through 27.3 beta 1 builds): once the page probes the system wallpaper container, packs can be written into the system wallpaper library, and everything installed can be removed again (the same verdict as the PosterBoard page itself)."),
                blockedReason: LilaCopy.localized("本机构建已过文件通道分界（构建 24C5049d 起，即 iOS 27.3 beta 2 及之后），跨应用容器访问被封，系统壁纸容器可能探测不到；页内会实测并给出真实原因，徽标不预先宣称可写（与系统壁纸库页内口径同一判定）。",
                                                  "This build is past the file-channel line (from build 24C5049d, iOS 27.3 beta 2 and later): cross-app container access is blocked, so the system wallpaper container may not be found. The page measures and states the real reason; the badge does not claim writability up front (the same verdict as the PosterBoard page itself)."))
        }

        // 9h. Cloud backup: the registry lists it available,
        // but no branch covered it, so the badge sat on
        // "unverified" forever — even on devices where the
        // server already holds backups this client uploaded
        // and confirmed by read-back. The verified state is
        // exactly that confirmation record (digest-matched
        // download, written only by `confirm(...)`); a stored
        // binding without a confirmation is set up but not yet
        // verified, and an out-of-scope signature closes the
        // cloud side by design (local backup is unaffected).
        if id == "extra.cloudBackup" {
            return cloudBackupAnnotation(signals: signals, evidence: evidence,
                                         fallbackNote: fallbackNote)
        }

        // 9i. Container-lease pages (the dialer theme, the
        // installed-wallpaper gallery): their route is the
        // cross-app container listing the Beautify probe
        // measures. A measured verdict decides here; an
        // unmeasured one falls through to the static
        // classification below, which cannot see the route.
        if id == "page.dialerTheme" || id == "page.installedWallpapers",
           let container = signals.beautifyContainerAccessAvailable {
            let prereq = FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("容器通道实测（Data/Application 列表）",
                                          "container route measurement (Data/Application listing)"),
                satisfied: container)
            if container {
                return make(.available, prerequisites: [prereq], recommendation: .asNeeded,
                            reason: LilaCopy.localized("美化中心实测：跨应用容器通道可达（授权与 Data/Application 列表均通过），可按需使用；写入前页面仍会备份原件。",
                                                       "Measured by the Beautify Centre: the cross-app container route answers (the grant and the Data/Application listing both pass), so it can be used as needed; the page still backs up the originals before writing."))
            }
            return make(.unavailable, prerequisites: [prereq], recommendation: .notRecommended,
                        reason: LilaCopy.localized("美化中心实测：跨应用容器通道未通过（Data/Application 列表失败），该功能写入不会生效；以功能页内实测为准。",
                                                   "Measured by the Beautify Centre: the cross-app container route did not pass (the Data/Application listing failed), so writes will not take effect; the feature page's own measurement decides."))
        }

        // 10. The unified card's static page classification:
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
        if id == "classic.fields" {
            return make(.undetermined,
                        prerequisites: [FeatureCapabilityPrerequisite(
                            title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
                            satisfied: signals.liveAccessAvailable)],
                        recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：逐键判定按机型与系统范围、实时值和哨兵状态在 MG 控制页逐键给出（MGKeyCompatibility）。",
                                                   "Not automatically determined: per-key verdicts are given on the MG Control page from model/iOS scope, live values and the sentinel state (MGKeyCompatibility)."))
        }

        // 11. Fallback: no real signal and no grounded static
        // classification covers this feature.
        return make(.undetermined, recommendation: .undetermined,
                    reason: LilaCopy.localized("未能自动判定：暂无真实信号覆盖此功能，按页面说明按需使用。",
                                               "Not automatically determined: no real signal covers this feature yet; follow the page's own description."))
    }

    // MARK: - eSIM wizard (dual condition, shared with the wizard)

    /// The eSIM wizard's annotation, built from the SAME pure
    /// eligibility the wizard page itself uses
    /// (`ESIMWizardEligibility`): the model verdict plus
    /// `writeBlocked` (sentinel gates this build AND no live
    /// lease was granted). An unmeasured lease never resolves
    /// to available: on a sentinel-gated build it stays
    /// undetermined until the access check has run.
    private static func esimAnnotation(
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        let eligibility = ESIMWizardEligibility(
            productType: signals.productType,
            modelNumber: signals.modelNumber,
            regionCode: nil,
            salesRegionSuffix: nil,
            sentinel: signals.esimSentinel ?? .unknownBuild(build: ""),
            liveAccessAvailable: signals.liveAccessAvailable == true)
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: "page.esimWizard", availability: availability,
                prerequisites: [
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("机型为国行 iPhone 18 Pro Max（A3718）",
                                                  "China-mainland iPhone 18 Pro Max (A3718)"),
                        satisfied: eligibility.modelVerdict == .mismatch
                            ? false
                            : (eligibility.modelVerdict == .unknown ? nil : true)),
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("核心写入通道（哨兵＋实测租约）",
                                                  "Core write channel (sentinel + measured lease)"),
                        satisfied: signals.liveAccessAvailable == nil
                            && VersionSentinel.gatesFunction(eligibility.sentinel)
                            ? nil : !eligibility.writeBlocked),
                ],
                recommendation: recommendation, recommendationReason: reason,
                evidence: evidence, staticNote: fallbackNote)
        }
        switch eligibility.modelVerdict {
        case .mismatch:
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("本向导只适用于国行 iPhone 18 Pro Max（A3718），本机机型不符，不要照此流程写卡（与向导页内自检同一判定）。",
                                                   "This wizard only applies to the China-mainland iPhone 18 Pro Max (A3718); this device's model does not match (the same verdict as the wizard's own self-check)."))
        case .unknown:
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：机型尚未读到，先等设备信息读取完成再看（与向导页内自检同一判定）。",
                                                   "Not automatically determined: the model has not been read yet; wait for the device read to finish (the same verdict as the wizard's own self-check)."))
        case .confirmed, .likely:
            if eligibility.canStart {
                return make(.available, recommendation: .asNeeded,
                            reason: eligibility.modelVerdict == .likely
                                ? LilaCopy.localized("机型像是 18 Pro Max，但监管型号没读到：开始前请到「设置 → 通用 → 关于本机」核对型号是 A3718（与向导页内自检同一判定）。",
                                                     "The model looks like an 18 Pro Max but the regulatory model could not be read: check in Settings → General → About that the model is A3718 before starting (the same verdict as the wizard's own self-check).")
                                : LilaCopy.localized("机型与写入通道双条件均已实测通过：国行 iPhone 18 Pro Max（A3718），且核心写入未被哨兵封堵或实测租约已拿到（与向导页内自检同一判定）。",
                                                     "Both measured conditions pass: China-mainland iPhone 18 Pro Max (A3718), and core writes are not sentinel-blocked or a live lease was granted (the same verdict as the wizard's own self-check)."))
            }
            if signals.liveAccessAvailable == nil {
                // The wizard shows a neutral "checking" state in
                // exactly this situation; the badge must not
                // conclude either way before the lease is read.
                return make(.undetermined, recommendation: .undetermined,
                            reason: LilaCopy.localized("未能自动判定：本机系统构建被哨兵封堵旧通道，实测租约尚未出结果——租约实测通过才可用，未通过则不可用（与向导页内自检同一判定）。",
                                                       "Not automatically determined: this build's legacy channel is sentinel-blocked and the live lease has not been measured yet — a granted lease makes it available, a denied one makes it unavailable (the same verdict as the wizard's own self-check)."))
            }
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("系统版本已封堵核心写入且实测租约未拿到，新卡写不进去；已写好的 eSIM 可能还能用。想写卡须用停留在 iOS 27.0–27.2.1 的设备（与向导页内自检同一判定）。",
                                                   "Core writes are blocked on this iOS build and no live lease was granted, so no new eSIM can be written; eSIMs already written may keep working. Use a device still on iOS 27.0–27.2.1 (the same verdict as the wizard's own self-check)."))
        }
    }

    // MARK: - App glass (file-channel sentinel overlay)

    /// The app-glass annotation once the file-channel sentinel
    /// is known: the sentinel state joins the prerequisites,
    /// and a blocked build overrides the token verdict with
    /// the block itself — on those builds the channel the
    /// feature rides is hard-stopped by the system, whatever
    /// the token says. A supported build keeps the token
    /// verdict untouched; an unreadable build keeps it too
    /// (the prerequisite row simply stays undecided).
    private static func appGlassAnnotation(
        base: FeatureCapabilityAnnotation,
        sentinel: VersionSentinelState,
        evidence: [String], fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        let sentinelPrereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("文件通道构建哨兵", "file-channel build sentinel"),
            satisfied: {
                switch sentinel {
                case .supported: return true
                case .blocked: return false
                case .unknownBuild: return nil
                }
            }())
        let prerequisites = base.prerequisites + [sentinelPrereq]
        if case .blocked(let build) = sentinel {
            // The hard block decides the badge on its own:
            // app glass rides the file channel, and from
            // 24C5049d the system hard-stops that channel.
            // The one apparent counterexample on record
            // (24C101 reporting success against a "blocked"
            // table) was traced by the page-side audit to a
            // false read-back in the probe store, not a real
            // write success, so it does not weaken the block.
            // Only the wording follows the token state, so
            // the badge and the page can never contradict
            // each other the way they did when a usable token
            // kept the badge at "experimental" here.
            let reason: String
            switch base.availability {
            case .available, .experimental:
                reason = LilaCopy.localized("本机构建（\(build)）自 iOS 27.3 beta 2 起已封堵 App 玻璃实际走的文件通道：尽管令牌实测可用，跨应用读写在本机仍然用不了，页面内同样按不可用处理。",
                                            "This build (\(build)) hard-blocks the file channel app glass actually rides, from iOS 27.3 beta 2 on: the token measures usable, but the cross-app reads and writes still cannot run here, and the page treats them as unavailable too.")
            case .unavailable:
                reason = LilaCopy.localized("本机构建（\(build)）已封堵 App 玻璃走的文件通道，且令牌通道实测也不可用，两条线一致：跨应用读写在本机用不了；先在签名体检处理令牌，仍不行再考虑停留在 27.3 beta 1 及之前构建的设备。",
                                            "This build (\(build)) blocks the file channel app glass rides, and the token channel also measures unusable — both lines agree the cross-app reads and writes cannot run here. Deal with the token on the signing check first; if that does not help, a device still on 27.3 beta 1 or earlier builds is unaffected.")
            case .undetermined:
                reason = LilaCopy.localized("本机构建（\(build)）已封堵 App 玻璃走的文件通道，这条硬线单独决定徽标：跨应用读写在本机用不了；令牌尚未实测，进入页面时会再实测，但不改变文件通道已被封堵的结论。",
                                            "This build (\(build)) blocks the file channel app glass rides, and that hard line decides the badge on its own: the cross-app reads and writes cannot run here. The token has not been measured yet and is measured when the page opens, but that does not change the file channel being blocked.")
            }
            return FeatureCapabilityAnnotation(
                featureID: base.featureID, availability: .unavailable,
                prerequisites: prerequisites, recommendation: .notRecommended,
                recommendationReason: reason,
                evidence: evidence, staticNote: fallbackNote)
        }
        return FeatureCapabilityAnnotation(
            featureID: base.featureID, availability: base.availability,
            prerequisites: prerequisites, recommendation: base.recommendation,
            recommendationReason: base.recommendationReason,
            evidence: evidence, staticNote: base.staticNote)
    }

    // MARK: - Facet measurement overlay (Beautify probe)

    /// The Beautify probe's Facet-route measurement, fed
    /// through the support centre as a resolver input: a
    /// measured-failing grant overrides a softer token verdict
    /// (the route every Facet page gates on does not work, so
    /// "token usable" alone must not keep the badge green),
    /// and a measured-working grant settles an otherwise
    /// undetermined verdict. It never overrides an existing
    /// unavailable verdict — a missing token and the app-glass
    /// sentinel block keep their own, more actionable reasons.
    private static func facetMeasuredOverlay(
        _ base: FeatureCapabilityAnnotation,
        measured: Bool?,
        experimental: Bool,
        evidence: [String], fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        guard let measured else { return base }
        let prereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("Facet 通道授权实测", "Facet route grant measurement"),
            satisfied: measured)
        if !measured {
            guard base.availability != .unavailable else { return base }
            return FeatureCapabilityAnnotation(
                featureID: base.featureID, availability: .unavailable,
                prerequisites: base.prerequisites + [prereq],
                recommendation: .notRecommended,
                recommendationReason: LilaCopy.localized(
                    "美化中心实测：Facet 文件通道的授权未通过，该通道写入不会生效；请以功能页内实测为准，排查令牌与证书。",
                    "Measured by the Beautify Centre: the Facet file route's grant did not pass, so writes over this route will not take effect; use the feature page's own measurement to check the token and certificate."),
                evidence: evidence, staticNote: fallbackNote)
        }
        guard base.availability == .undetermined else { return base }
        return FeatureCapabilityAnnotation(
            featureID: base.featureID,
            availability: experimental ? .experimental : .available,
            prerequisites: base.prerequisites + [prereq],
            recommendation: .asNeeded,
            recommendationReason: experimental
                ? LilaCopy.localized(
                    "美化中心实测：Facet 文件通道授权已通过，通道已具备；该模块属实验性质，效果以真机观察为准。",
                    "Measured by the Beautify Centre: the Facet file route's grant passed, so the channel is in place; this module is experimental and its effect is confirmed on device.")
                : LilaCopy.localized(
                    "美化中心实测：Facet 文件通道授权已通过，通道已具备，可按需使用。",
                    "Measured by the Beautify Centre: the Facet file route's grant passed, so the channel is in place and can be used as needed."),
            evidence: evidence, staticNote: fallbackNote)
    }

    // MARK: - Virtual location (tunnel + pairing)

    /// The virtual-location annotation: packet-tunnel first
    /// (no tunnel entitlement, no route at all), then — on
    /// the built-in loopback route only — the pairing verdict.
    /// The live verify outcome, when the support centre read
    /// it from the shared view model, outranks the stored
    /// record: a record proves a pairing completed once, the
    /// outcome proves whether the handshake still verifies.
    private static func dvtLocationAnnotation(
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        let id = "page.dvtLocation"
        func make(_ availability: FeatureCapabilityAvailability,
                  prerequisites: [FeatureCapabilityPrerequisite],
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: prerequisites, recommendation: recommendation,
                recommendationReason: reason, evidence: evidence,
                staticNote: fallbackNote)
        }
        let tunnelPrereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("packet-tunnel 签名权限", "packet-tunnel entitlement"),
            satisfied: signals.packetTunnelEntitlement)
        let pairingSatisfied: Bool?
        switch signals.dvtPairingOutcome {
        case .verified: pairingSatisfied = true
        case .checkedFailed: pairingSatisfied = false
        case nil: pairingSatisfied = signals.dvtPairingRecordPresent
        }
        let pairingPrereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("本机回环配对", "built-in loopback pairing"),
            satisfied: pairingSatisfied)
        let prerequisites = [tunnelPrereq, pairingPrereq]
        switch signals.packetTunnelEntitlement {
        case false:
            return make(.unavailable, prerequisites: prerequisites, recommendation: .notRecommended,
                        reason: LilaCopy.localized("签名实读不含 packet-tunnel 权限，无法在本机建立隧道连接，虚拟定位用不了；换权限完整的证书重装后即可使用（节点与订阅的导入管理不依赖此权限）。",
                                                   "The signed entitlements have no packet-tunnel value, so no tunnel connection can start here and virtual location is unavailable; reinstall with a complete certificate to use it (importing and managing nodes never needed it)."))
        case nil:
            return make(.undetermined, prerequisites: prerequisites, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：尚未实读本机签名权限，进入虚拟定位页会给出明确结论。",
                                                   "Not automatically determined: the signed entitlements have not been read yet; the Virtual Location page states the verdict explicitly."))
        case true:
            break
        }
        // External tunnel routes never pair with this device;
        // pairing gates only the built-in loopback.
        if signals.dvtPairingApplicable == false {
            return make(.available, prerequisites: [tunnelPrereq], recommendation: .asNeeded,
                        reason: LilaCopy.localized("当前走外部隧道提供方路线，不需要本机回环配对；签名实读包含 packet-tunnel 权限，可按需使用。",
                                                   "The selected route is an external tunnel provider, which needs no loopback pairing with this device; the signed entitlements include packet-tunnel, so it can be used as needed."))
        }
        switch signals.dvtPairingOutcome {
        case .verified:
            return make(.available, prerequisites: prerequisites, recommendation: .asNeeded,
                        reason: LilaCopy.localized("签名实读包含 packet-tunnel 权限，且本机回环配对已在本次启动中验证通过，可按需使用。",
                                                   "The signed entitlements include packet-tunnel, and the loopback pairing has verified successfully this launch, so it can be used as needed."))
        case .checkedFailed:
            return make(.unavailable, prerequisites: prerequisites, recommendation: .notRecommended,
                        reason: LilaCopy.localized("最近一次配对验证未通过：探测能连通，但配对握手没有完成（页内诊断行有失败阶段与错误码）。到虚拟定位页保持解锁亮屏后重新检查，仍失败再重新配对。",
                                                   "The latest pairing verify did not pass: the probe connects, but the pairing handshake did not complete (the page's diagnostic line names the stage and error code). Keep the device unlocked and lit, re-check on the Virtual Location page, and re-pair if it still fails."))
        case nil:
            break
        }
        switch signals.dvtPairingRecordPresent {
        case true:
            return make(.available, prerequisites: prerequisites, recommendation: .asNeeded,
                        reason: LilaCopy.localized("签名实读包含 packet-tunnel 权限，且已有本机回环配对记录；本次启动尚未复验，进入虚拟定位页会自动复验。",
                                                   "The signed entitlements include packet-tunnel and a loopback pairing record exists; it has not been re-verified this launch — opening the Virtual Location page re-verifies it automatically."))
        case false:
            if signals.dvtPairingApplicable == true {
                return make(.unavailable, prerequisites: prerequisites, recommendation: .notRecommended,
                            reason: LilaCopy.localized("尚未完成本机回环配对，虚拟定位用不了；到虚拟定位页按引导完成一次配对后即可使用。",
                                                       "Loopback pairing with this device has not been completed, so virtual location is unavailable; complete the guided pairing once on the Virtual Location page to use it."))
            }
            return make(.undetermined, prerequisites: prerequisites, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：没有读到配对记录，且当前隧道提供方未读到，无法判定是否需要配对；进入虚拟定位页会给出明确结论。",
                                                   "Not automatically determined: no pairing record was read and the current tunnel provider could not be read either, so whether pairing is needed cannot be judged; the Virtual Location page states the verdict explicitly."))
        case nil:
            return make(.undetermined, prerequisites: prerequisites, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：配对记录尚未读到（钥匙串读取未完成），进入虚拟定位页会给出明确结论。",
                                                   "Not automatically determined: the pairing record has not been read yet (the Keychain read did not complete); the Virtual Location page states the verdict explicitly."))
        }
    }

    // MARK: - Sentinel-channel pages (splash lock, PosterBoard)

    /// The shared annotation for pages whose own code gates on
    /// the build sentinel and then MEASURES on the page (the
    /// splash lock's lease→hotd0g attempts, the PosterBoard
    /// store's container probe): window open → available;
    /// sentinel-blocked → experimental (a real measured path
    /// remains, its outcome is the page's to state); build
    /// unread → undetermined. Never the static page
    /// classification — both pages write system state.
    private static func sentinelChannelAnnotation(
        featureID id: String,
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?,
        openReason: String, blockedReason: String
    ) -> FeatureCapabilityAnnotation {
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: [
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("文件通道构建哨兵", "file-channel build sentinel"),
                        satisfied: signals.fileChannelSentinel.flatMap {
                            switch $0 {
                            case .supported: return true
                            case .blocked: return false
                            case .unknownBuild: return nil
                            }
                        }),
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
                        satisfied: signals.liveAccessAvailable),
                ],
                recommendation: recommendation, recommendationReason: reason,
                evidence: evidence, staticNote: fallbackNote)
        }
        switch signals.fileChannelSentinel {
        case .supported:
            return make(.available, recommendation: .asNeeded, reason: openReason)
        case .blocked:
            return make(.experimental, recommendation: .asNeeded, reason: blockedReason)
        case .unknownBuild, nil:
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("未能自动判定：本机系统构建号尚未读到，通道窗口无法判定；进入页面会按本机构建给出明确结论。",
                                                   "Not automatically determined: this device's OS build has not been read yet, so the channel window cannot be judged; the page states the verdict for this build explicitly."))
        }
    }

    // MARK: - Cloud backup (binding + server-confirmed state)

    /// The cloud-backup annotation, from the backup layer's
    /// own stored state. Verified means one thing only: an
    /// upload whose bytes the client downloaded back from the
    /// server and matched by digest (`confirm(...)` writes
    /// the confirmed version, nothing else does). A stored
    /// binding alone is setup, not verification; a pending
    /// upload is neither; an out-of-scope signature closes
    /// the cloud side by design and says so.
    private static func cloudBackupAnnotation(
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: "extra.cloudBackup", availability: availability,
                prerequisites: [
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("签名在云备份服务范围内（紫序证书）", "Signing inside the cloud-backup scope (LilaShift certificates)"),
                        satisfied: signals.cloudBackupScopeOurs),
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("本机已绑定云备份", "Cloud backup bound on this device"),
                        satisfied: signals.cloudBackupBound),
                    FeatureCapabilityPrerequisite(
                        title: LilaCopy.localized("服务器回读核实", "Server read-back confirmation"),
                        satisfied: signals.cloudBackupConfirmedVersion != nil
                            ? true
                            : (signals.cloudBackupBound == true ? false : nil)),
                ],
                recommendation: recommendation, recommendationReason: reason,
                evidence: evidence, staticNote: fallbackNote)
        }
        if let version = signals.cloudBackupConfirmedVersion {
            return make(.available, recommendation: .asNeeded,
                        reason: LilaCopy.localized("已绑定且已验证：服务器持有本机上传的云备份（最新已确认版本 \(version)），该记录只在上传字节被下载回读、摘要核对一致后才写入。恢复时仍验本机密钥。",
                                                   "Bound and verified: the server holds a cloud backup uploaded from this device (latest confirmed version \(version)) — that record is written only after the uploaded bytes are downloaded back and matched by digest. Restores still prove the device key."))
        }
        if signals.cloudBackupScopeOurs == false {
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("云端上传只服务紫序证书（自有团队线与合作线）签名的安装，当前签名不在服务范围，云端上传关闭；本地备份不受影响，照常可用。",
                                                   "Cloud upload serves only installs signed with LilaShift certificates (the team line and the partner line); this signature is outside that scope, so cloud upload is off. Local backup is unaffected and keeps working."))
        }
        if signals.cloudBackupBound == true {
            if signals.cloudBackupUploadPending == true {
                return make(.undetermined, recommendation: .undetermined,
                            reason: LilaCopy.localized("已绑定，有一份上传正等待服务器回读核实；核实通过前不记为已验证，打开云备份页可查看进度与原因。",
                                                       "Bound, with one upload still waiting for the server read-back confirmation; it does not count as verified until that passes — open the Cloud Backup page for its progress and reason."))
            }
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("已绑定，但尚无经服务器回读核实的备份记录；完成一次备份并通过回读核实后，这里会显示已验证。",
                                                   "Bound, but no backup has been confirmed by server read-back yet; once a backup completes and passes read-back confirmation, this shows verified."))
        }
        if signals.cloudBackupBound == false {
            return make(.undetermined, recommendation: .undetermined,
                        reason: LilaCopy.localized("尚未绑定云备份：在云备份页开启并完成首次备份后，服务器回读核实的结果会反映到这里。",
                                                   "Cloud backup is not bound yet: enable it on the Cloud Backup page and complete a first backup, and the server read-back result will show here."))
        }
        return make(.undetermined, recommendation: .undetermined,
                    reason: LilaCopy.localized("未能自动判定：绑定状态尚未读到，打开云备份页可看本机绑定与最近备份的真实状态。",
                                               "Not automatically determined: the binding state has not been read yet; open the Cloud Backup page for this device's binding and latest-backup state."))
    }

    // MARK: - Aggregation

    /// The standing note for aggregate entries: an unverified
    /// badge means the per-item verdicts have not been
    /// completed — it never means the feature cannot be used.
    static var unverifiedAggregationReason: String {
        LilaCopy.localized(
            "未验证＝尚未完成逐项判定，不代表不可用；点进页面可看逐项判定结果。",
            "Unverified means the per-item verdicts have not been completed yet — it does not mean the feature cannot be used; open the page for the per-item verdicts.")
    }

    /// Aggregates member evaluations into one entry's
    /// annotation. Returns `nil` when no member has any
    /// evaluation at all (nothing to aggregate — the caller
    /// falls back to undetermined). Rules, in order:
    /// any member `.conflict`/`.unsupported` → unavailable with
    /// the first such member's reason; the AI language cap (a
    /// device language other than en-US caps the aggregate at
    /// not-ready, mirroring `R2EligibilityCheck`); unknowns in
    /// the majority → undetermined; any `.eligibleToEnable` →
    /// available; all `.nativeSupported`/`.alreadyConfigured`
    /// → available (already in place).
    private static func aggregateAnnotation(
        id: String, memberIDs: [String], applyLanguageCap: Bool,
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation? {
        let members = memberIDs.compactMap { signals.evaluations[$0] }
        guard !members.isEmpty else { return nil }
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: [FeatureCapabilityPrerequisite(
                    title: LilaCopy.localized("成员逐项资格判定（\(members.count)/\(memberIDs.count) 项已判定）",
                                              "Per-item member verdicts (\(members.count)/\(memberIDs.count) judged)"),
                    satisfied: availability == .undetermined ? nil : availability == .available)],
                recommendation: recommendation, recommendationReason: reason,
                evidence: evidence, staticNote: fallbackNote)
        }
        if let blocked = members.first(where: {
            $0.eligibility == .conflict || $0.eligibility == .unsupported
        }) {
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("逐项判定中有待处理项：", "A member verdict needs attention: ")
                            + blocked.title + " — " + blocked.reason)
        }
        if applyLanguageCap, let language = signals.deviceLanguage,
           language != R2EligibilityCheck.requiredDeviceLanguage {
            return make(.unavailable, recommendation: .notRecommended,
                        reason: LilaCopy.localized("待处理：设备语言需 English (US)——资格判定要求设备语言为 English (US)，当前为 \(language)；到系统设置 → 通用 → 语言与地区把 English (US) 排到第一位（与详情页自检同一口径）。",
                                                   "Needs a step: the device language must be English (US) — eligibility requires it and the current language is \(language); in Settings → General → Language & Region, put English (US) first (the same rule as the detail page's self-check)."))
        }
        let unknownCount = members.filter { $0.eligibility == .unknown }.count
        if unknownCount * 2 > members.count {
            return make(.undetermined, recommendation: .undetermined,
                        reason: Self.unverifiedAggregationReason)
        }
        if members.contains(where: { $0.eligibility == .eligibleToEnable }) {
            return make(.available, recommendation: .recommended,
                        reason: LilaCopy.localized("逐项判定汇总：成员项均可开启或已就绪，无冲突项（逐项结果在页面内查看）。",
                                                   "Aggregated from the per-item verdicts: every member can be enabled or is already in place, with no conflicts (per-item results are on the page)."))
        }
        if unknownCount > 0 {
            return make(.undetermined, recommendation: .undetermined,
                        reason: Self.unverifiedAggregationReason)
        }
        return make(.available, recommendation: .asNeeded,
                    reason: LilaCopy.localized("逐项判定汇总：成员项已全部就绪（原生支持或已配置），无冲突项（逐项结果在页面内查看）。",
                                               "Aggregated from the per-item verdicts: every member is already in place (natively supported or configured), with no conflicts (per-item results are on the page)."))
    }

    // MARK: - Presets

    /// Presets whose subject is Siri itself. Their annotation
    /// carries the measured Siri entitlement as a prerequisite,
    /// in the same three-state shape as the channel
    /// prerequisite (met / not met / not read). It is evidence,
    /// not a gate: nothing in these presets' own code blocks
    /// on the app's Siri entitlement, so availability still
    /// comes from the evaluation alone — but a missing
    /// entitlement is now visible with its state instead of
    /// the signal being produced and never consumed.
    private static let siriDependentPresetIDs: Set<String> = [
        "preset.siriAIMode", ChinaUnlock.siriAIModeID,
    ]

    private static func presetAnnotation(
        id: String, evaluation: LilaFeatureEvaluation,
        signals: FeatureCapabilitySignals, evidence: [String],
        fallbackNote: String?
    ) -> FeatureCapabilityAnnotation {
        let channelPrereq = FeatureCapabilityPrerequisite(
            title: LilaCopy.localized("MobileGestalt 实时访问通道", "MobileGestalt live access"),
            satisfied: signals.liveAccessAvailable)
        var prerequisites = [channelPrereq]
        if siriDependentPresetIDs.contains(id) {
            prerequisites.append(FeatureCapabilityPrerequisite(
                title: LilaCopy.localized("Siri 签名权限", "Siri entitlement"),
                satisfied: signals.siriEntitlement))
        }
        func make(_ availability: FeatureCapabilityAvailability,
                  recommendation: FeatureCapabilityRecommendation,
                  reason: String) -> FeatureCapabilityAnnotation {
            FeatureCapabilityAnnotation(
                featureID: id, availability: availability,
                prerequisites: prerequisites, recommendation: recommendation,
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
