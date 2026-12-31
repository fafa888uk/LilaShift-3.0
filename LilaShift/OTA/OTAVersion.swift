// SPDX-License-Identifier: GPL-3.0-only
// OTA 版本比较、兼容性判断、灰度分桶与更新状态评估。
// 本文件全部为纯函数与值类型，可在任意线程安全调用。

import Foundation

// MARK: - 语义版本

/// 语义版本号（主.次.修订），支持两段或三段写法。
struct OTASemanticVersion: Comparable, Equatable, Hashable, Sendable, CustomStringConvertible {
    var major: Int
    var minor: Int
    var patch: Int

    /// 从字符串解析版本号：允许 2 或 3 段，缺失修订号时补 0；
    /// 每段必须为非负纯数字，否则返回 nil。
    init?(_ parsing: String) {
        let trimmed = parsing.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isNumber }),
                  let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers.count == 3 ? numbers[2] : 0
    }

    /// Direct construction (the parsing init suppresses the
    /// memberwise one). `zero` replaces the old force-unwrapped
    /// `OTASemanticVersion("0.0.0")!` fallbacks: a fallback that
    /// itself relies on a force unwrap is a crash waiting for a
    /// parser change.
    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    static let zero = OTASemanticVersion(major: 0, minor: 0, patch: 0)

    /// 按主、次、修订依次比较大小。
    static func < (lhs: OTASemanticVersion, rhs: OTASemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    var description: String { "\(major).\(minor).\(patch)" }
}

// MARK: - 兼容性

/// 设备系统与客户端版本兼容性判断。
enum OTACompatibility {
    /// 当前设备系统版本。
    static var deviceVersion: OTASemanticVersion {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        // operatingSystemVersion 的 patchVersion 即修订号，可直接组装。
        return OTASemanticVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
            ?? .zero
    }

    /// 判断给定设备系统版本是否满足清单的最低系统要求。
    static func isDeviceCompatible(_ m: OTAReleaseManifest, device: OTASemanticVersion) -> Bool {
        guard let minimum = OTASemanticVersion(m.minimumIOS) else { return false }
        return device >= minimum
    }

    /// 判断当前客户端版本是否不低于清单要求的最低受支持版本。
    static func isClientSupported(current: OTASemanticVersion, manifest: OTAReleaseManifest) -> Bool {
        guard let minimum = OTASemanticVersion(manifest.minimumSupportedVersion) else { return false }
        return current >= minimum
    }
}

// MARK: - 灰度分桶

/// 基于安装标识的稳定灰度分桶：同一设备始终落入同一桶。
enum OTARollout {
    /// 计算安装标识的桶号：FNV-1a 64 位哈希后对 100 取模，结果在 0..<100。
    static func bucket(installID: String) -> Int {
        // FNV-1a 64 位：起始偏移基数与质数均为公开标准常量。
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        for byte in installID.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return Int(hash % 100)
    }

    /// 判断安装标识是否被纳入给定百分比的灰度范围。
    static func isIncluded(installID: String, percentage: Int) -> Bool {
        let clamped = max(0, min(100, percentage))
        return bucket(installID: installID) < clamped
    }
}

// MARK: - 更新状态

/// 一次更新检查的评估结论。
enum OTAUpdateStatus: Equatable {
    /// 已是最新版本。
    case upToDate
    /// 有可用更新；`forced` 为真表示当前版本低于最低受支持版本，必须更新。
    case updateAvailable(forced: Bool)
    /// 目标版本已被撤销，给出警告。
    case revokedWarning
    /// 设备系统版本不满足要求。
    case incompatibleDevice
    /// 用户已忽略该版本。
    case ignored
    /// 未命中灰度发布范围。
    case rolloutExcluded
    /// 清单包型与当前安装包不一致（错误变体拦截）。
    case variantMismatch
}

/// 更新状态评估器，按固定优先级顺序得出唯一结论。
enum OTAUpdateEvaluator {
    /// 评估顺序：包型不符 → 已撤销 → 设备不兼容 → 无新版本
    /// → 已忽略 → 灰度未命中 → 有更新。包型门禁在最前：
    /// 同构建号的另一包型绝不算更新，也不触发其他状态。
    /// `installedVariant` 为 nil（旧调用）时跳过包型门禁，
    /// 正式路径必须传入真实安装包型。
    static func evaluate(currentVersion: OTASemanticVersion,
                         currentBuild: Int,
                         manifest: OTAReleaseManifest,
                         installID: String,
                         ignoredVersions: Set<String>,
                         installedVariant: OTAPackageVariant? = nil) -> OTAUpdateStatus {
        if let installedVariant,
           !manifest.effectiveVariant.accepts(installed: installedVariant) {
            return .variantMismatch
        }
        if manifest.revoked {
            return .revokedWarning
        }
        if !OTACompatibility.isDeviceCompatible(manifest, device: OTACompatibility.deviceVersion) {
            return .incompatibleDevice
        }
        guard let manifestVersion = manifest.semanticVersion else {
            return .upToDate
        }
        let isNewer = manifestVersion > currentVersion
            || (manifestVersion == currentVersion && manifest.buildNumber > currentBuild)
        if !isNewer {
            return .upToDate
        }
        if ignoredVersions.contains(manifest.version) {
            return .ignored
        }
        if !OTARollout.isIncluded(installID: installID, percentage: manifest.rolloutPercentage) {
            return .rolloutExcluded
        }
        let forced = !OTACompatibility.isClientSupported(current: currentVersion, manifest: manifest)
        return .updateAvailable(forced: forced)
    }
}
