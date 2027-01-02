// SPDX-License-Identifier: GPL-3.0-only
// App 内更新走不通时的官网直装联动出口（第九项）。
//
// 团队不一致、收据读不到等「本机签不了」的原因出现时，
// 失败页除了文字原因，还直接给一个打开官网直装站的按钮，
// 深链带上失败原因与版本上下文，站侧按 reason 把用户落
// 到这台设备的状态页（接口约定见回交第九节）。深链只带
// 非敏感上下文：原因枚举、版本与构建号、包型与通道；
// 绝不带完整 UDID、云备份令牌、证书或描述文件内容。
import SwiftUI

/// The direct-install fallback button for an OTA handoff
/// rejection. Renders nothing for reasons the install site
/// cannot help with (`installSiteReason == nil`).
struct InstallSiteUpdateFallback: View {
    @ObservedObject var center: OTAUpdateCenter
    let reason: OTAUpdateHandoffError

    var body: some View {
        if let code = reason.installSiteReason,
           let url = Self.url(center: center, reasonCode: code) {
            Link(destination: url) {
                Label(LilaCopy.localized("去官网直装更新",
                                         "Update via the official direct-install site"),
                      systemImage: "safari")
            }
            .buttonStyle(.bordered)
        }
    }

    /// Builds the deep link. Query items, in order:
    /// src=ota, reason=<enum>, from_version, from_build,
    /// target_version, target_build, variant, channel.
    /// The site routes by `reason` to the device's own status
    /// page; unknown devices keep the reason and target
    /// context through identification and land in the same
    /// place. No device identifier is carried — the site
    /// identifies the device through its own flow.
    static func url(center: OTAUpdateCenter, reasonCode: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "install.fafa888.uk"
        components.path = "/update"
        var items = [
            URLQueryItem(name: "src", value: "ota"),
            URLQueryItem(name: "reason", value: reasonCode),
            URLQueryItem(name: "from_version", value: center.currentVersionString),
            URLQueryItem(name: "from_build", value: String(center.currentBuild)),
        ]
        if let manifest = center.latestManifest {
            items.append(URLQueryItem(name: "target_version", value: manifest.version))
            items.append(URLQueryItem(name: "target_build", value: String(manifest.buildNumber)))
            items.append(URLQueryItem(name: "variant", value: manifest.effectiveVariant.rawValue))
        }
        items.append(URLQueryItem(name: "channel", value: center.channel.rawValue))
        components.queryItems = items
        return components.url
    }
}
