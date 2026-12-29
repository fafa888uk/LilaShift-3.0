// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetAccessTier.swift
//  The signing-tier gate shared by every Facet write path.
//
//  60000006 tiered the HOME CARD's wording by signing method,
//  but the actual write paths never consulted the tier: any
//  grant failure in AppGlass (and the same collapse in the
//  container enumeration) was reported as "token invalid,
//  paste a fresh blobswap token" — including to users whose
//  signing (wildcard / bound-bundle / free-dev) never uses a
//  pasted token at all, because the shim grants by itself.
//  On a bound-bundle iOS 27.3.1 device that sent the user to
//  re-paste a token that could not change anything, while the
//  real failure (the Containers-root bookmark grant, or the
//  shim XPC channel stalling) stayed hidden.
//
//  This type is the one place that knows the tier, classified
//  with the same pure classifier the home card uses
//  (`HomeTokenCertSnapshot.classify`), and the one place that
//  turns an underlying channel failure into user-facing text:
//  - direct tiers (wildcard / bound-bundle / free-dev) and
//    unsandboxed installs: the REAL underlying failure, stated
//    as a channel/system problem, never a token problem;
//  - the random-bundle tier (the only one that depends on a
//    pasted token): the token remedy, split by observed token
//    state — never imported vs saved-but-rejected (stale after
//    reboot) vs live-but-not-covering this path;
//  - unread signing: the real failure, with the uncertainty
//    stated instead of a guessed remedy.

import Foundation

enum FacetAccessTier: Equatable {
    /// TrollStore-style install: no sandbox, no token, no shim.
    case unsandboxed
    /// The shim grants by itself under this signing; a pasted
    /// token is never in the loop.
    case direct(HomeSigningMethod)
    /// Random-bundle certificate: the only tier that depends on
    /// a pasted blobswap token.
    case tokenRequired
    /// Entitlements could not be read, so no tier can be
    /// claimed either way.
    case unread

    /// The running build's tier, classified once per process
    /// from the embedded entitlements (the same Mach-O read the
    /// home card performs).
    static let current: FacetAccessTier = {
        if Hotd0g.isUnsandboxed { return .unsandboxed }
        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        // Expiry only separates free/dev from bound-bundle, and
        // both are direct tiers, so nil is fine for the gate.
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements,
            bundleID: Bundle.main.bundleIdentifier ?? "",
            expiry: nil)
        switch snap.method {
        case .wildcard, .boundBundle, .freeOrDev:
            return .direct(snap.method)
        case .randomBundle:
            return .tokenRequired
        case .unread:
            return .unread
        }
    }()

    /// Short label naming the channel that actually grants
    /// access on this tier, for store status lines and logs
    /// (60000009, F-18: CardStore / StatusBarStore / PlistStore
    /// hardcoded "令牌通道" on every tier, so direct-tier
    /// installs were told in their own logs that a token channel
    /// had granted access that never involved a token).
    var channelLabel: String {
        switch self {
        case .unsandboxed: return ArText.d("无沙盒直达")
        case .direct: return ArText.d("签名自授权通道")
        case .tokenRequired: return ArText.d("令牌通道")
        case .unread: return ArText.d("通道未定")
        }
    }

    /// True when this tier's access never involves a pasted
    /// token, so no failure here may be worded as a token
    /// problem.
    var neverNeedsToken: Bool {
        switch self {
        case .unsandboxed, .direct: return true
        case .tokenRequired, .unread: return false
        }
    }

    /// Whether any saved token is actually live in this process,
    /// judged across BOTH token ledgers. Two independent consume
    /// implementations read the same saved strings — this type's
    /// `Hotd0g` ledger and the GX layer's `GXSandboxToken` ledger
    /// (consumed at launch) — and a sandbox extension can only be
    /// consumed once per process, so whichever side consumed a
    /// token first owns the record and the other side's ledger
    /// stays empty even though the token is live and covering
    /// paths. Judging liveness from the Hotd0g ledger alone
    /// reported live tokens as "rejected by the system (stale
    /// after reboot)" and sent users to regenerate tokens that
    /// could not change anything (60000010, fix 5). Pure, so the
    /// ledger combinations are unit-testable.
    enum TokenLiveness: Equatable {
        case noneSaved
        case live
        case savedButDead
    }

    static func tokenLiveness(savedCount: Int,
                              hotd0gPaths: [String],
                              gxPaths: [String]) -> TokenLiveness {
        if savedCount == 0 { return .noneSaved }
        return (hotd0gPaths.isEmpty && gxPaths.isEmpty) ? .savedButDead : .live
    }

    /// The running process's token liveness, from the union of
    /// the two ledgers.
    static var currentTokenLiveness: TokenLiveness {
        tokenLiveness(savedCount: Hotd0g.savedTokenStrings.count,
                      hotd0gPaths: Hotd0g.activeTokenPaths,
                      gxPaths: GXSandboxToken.activeTokenPaths())
    }

    /// User-facing text for a channel failure, tier-aware.
    /// `underlying` is the real failure detail (grant stage,
    /// errno text, XPC detail); `target` is the path access was
    /// needed for, used only by the token tier's coverage case.
    static func failureText(underlying: String, target: String) -> String {
        switch current {
        case .unsandboxed:
            // No channel is involved at all; surface the failure
            // as-is rather than inventing a channel story.
            return underlying
        case .direct(let method):
            return LilaCopy.localized(
                "访问通道失败：\(underlying)。当前签名是\(method.label)，可直接授权、无需令牌，这次失败与令牌无关；多为系统版本已限制该通道，或助手服务未响应。请把这行提示截图反馈。",
                "Access channel failed: \(underlying). The current signing (\(method.label)) grants access directly and never uses a token, so this failure is not a token problem — the iOS version may have restricted the channel, or the helper service did not respond. Screenshot this message and send it back.")
        case .tokenRequired:
            switch currentTokenLiveness {
            case .noneSaved:
                return LilaCopy.localized(
                    "当前签名（随机包名证书）需要沙盒令牌，但还没有导入任何令牌。请打开紫序令牌助手生成令牌，复制后切回紫序自动导入，或在令牌页手动粘贴。",
                    "This signing (random-bundle certificate) needs a sandbox token, and none has been imported yet. Generate one in the LilaShift token helper, copy it, then switch back to import it automatically, or paste it on the token page.")
            case .savedButDead:
                return LilaCopy.localized(
                    "已保存的令牌已被系统拒绝（多为重启后失效，属正常现象）。请回紫序令牌助手重新生成令牌，复制后切回紫序自动导入再重试。",
                    "The saved token was rejected by the system (usually because it predates the last reboot — that is normal). Generate a fresh token in the LilaShift token helper, copy it, switch back to import it, then try again.")
            case .live:
                return LilaCopy.localized(
                    "已导入的令牌未覆盖目标路径 \(target)：\(underlying)。请在令牌助手里补生成覆盖该路径的令牌后重新导入。",
                    "The imported token does not cover the target path \(target): \(underlying). In the token helper, also generate a token covering that path and import it again.")
            }
        case .unread:
            return LilaCopy.localized(
                "访问通道失败：\(underlying)。签名方式未读取到，无法判断是否需要令牌；请先到「签名体检」确认签名状态，并把这行提示截图反馈。",
                "Access channel failed: \(underlying). The signing method could not be read, so whether a token is needed cannot be determined; check the signing status on the Signing Checkup page and screenshot this message.")
        }
    }
}
