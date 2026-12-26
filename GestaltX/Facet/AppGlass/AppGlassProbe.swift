// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Shared verdict model for the read-only glass probes
/// (roadmap item 3, 2026-12-26).
///
/// Every probe checks each storage FORM an app may keep its
/// glass configuration in, and reports per form: hit, or a
/// classified miss. A probe never upgrades a miss into a
/// success: when no form matches, the verdict names the
/// reason for every form tried (app not installed, container
/// unreachable, config form absent, glass keys absent,
/// unparseable) and states that nothing was written.
///
/// Xiaohongshu note: on iOS the mainland ("小红书") and
/// overseas ("rednote") editions are ONE app — App Store ID
/// 741292507, bundle `com.xingin.discover`, in every storefront
/// (the split is account-side: mainland accounts vs the
/// Singapore-operated rednote accounts). There is no second
/// iOS bundle, container or key set to probe. What actually
/// varies on a device is the container's config FORM, so the
/// probe checks both forms the app is known to use and
/// reports each one separately.
enum GlassProbeMiss: Equatable {
    /// No container for the bundle: the app is not installed.
    case notInstalled
    /// A container exists but its files cannot be read
    /// through the available channels.
    case containerUnreachable(String)
    /// The container is readable but this config form is
    /// absent (app never launched, or a version whose
    /// storage layout differs from the verified form).
    case configFormAbsent
    /// The form exists but carries none of the glass keys.
    case glassKeysAbsent
    /// The form exists but cannot be parsed.
    case parseFailed(String)

    var reasonZH: String {
        switch self {
        case .notInstalled:
            return "未安装该应用（未找到数据容器）"
        case .containerUnreachable(let detail):
            return "容器不可达：\(detail)"
        case .configFormAbsent:
            return "配置形态不存在（未打开过该应用，或当前版本存储布局与已验证形态不同）"
        case .glassKeysAbsent:
            return "配置形态存在，但玻璃键不存在（该版本未下发玻璃配置）"
        case .parseFailed(let detail):
            return "配置无法解析：\(detail)"
        }
    }
}

/// One storage form's probe outcome.
struct GlassProbeForm {
    /// Human-readable form name, e.g. "sqlite（UnifyStorage.sqlite）".
    let form: String
    /// Candidate glass-key rows / entries found in this form.
    let hits: Int
    /// Non-nil when this form did not yield a usable read.
    let miss: GlassProbeMiss?

    var matched: Bool { miss == nil && hits > 0 }

    var lineZH: String {
        if let miss {
            return "  \(form)：未命中 — \(miss.reasonZH)"
        }
        if hits > 0 {
            return "  \(form)：命中 \(hits) 项玻璃键"
        }
        return "  \(form)：可读，但玻璃键不存在（该版本未下发玻璃配置）"
    }
}

enum GlassProbeVerdict {
    /// Closing lines for a multi-form probe. `liveHint` is the
    /// caller-supplied note about which form looks live (e.g.
    /// by modification time) when more than one form matched.
    static func lines(forms: [GlassProbeForm], liveHint: String? = nil) -> [String] {
        var lines = ["[探查结论]"]
        lines.append(contentsOf: forms.map { $0.lineZH })
        let matched = forms.filter { $0.matched }
        switch matched.count {
        case 0:
            lines.append("  结论：全部形态均未命中（原因见上），未做任何写入。")
        case 1:
            lines.append("  结论：实际命中的形态为 \(matched[0].form)。")
        default:
            lines.append("  结论：多个形态均有命中："
                + matched.map { $0.form }.joined(separator: "、") + "。")
            if let liveHint {
                lines.append("  \(liveHint)")
            }
        }
        return lines
    }
}
