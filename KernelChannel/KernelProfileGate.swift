// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelProfileGate.swift
//  LilaShift
//
//  The device/build gate for the experimental kernel channel.
//  Support is a property of an exact (product type, OS build)
//  pair, never of a version range: the channel's backend derives
//  its target from the exact kernelcache and fails closed on
//  unknown layouts, so this gate only admits pairs that are
//  recorded below, each with its verification grade. A pair that
//  was never hardware-verified is graded .unverified and shown
//  as such — it is never presented as supported-and-proven.
//
//  The window itself is a hard fact of the channel: the
//  underlying issue is fixed from iOS 27.3 beta 1 (24C5037i),
//  and iOS 26.x / 18.x are not affected at all, so builds outside
//  iOS 27.0–27.2.1 are out of window before any pair lookup.
//

import Foundation

enum KernelProfileGrade: Equatable, Sendable {
    /// The pair completed separate hardware validation upstream.
    case verified
    /// The pair is listed by a downstream profile table but has
    /// not been run on that hardware; treat as unproven.
    case unverified
}

struct KernelDeviceProfile: Equatable, Sendable {
    let productType: String
    let osBuild: String
    let grade: KernelProfileGrade
    let note: String
}

enum KernelProfileVerdict: Equatable, Sendable {
    /// Exact pair recorded; the backend may be asked to start.
    case match(KernelDeviceProfile)
    /// Outside the channel's system window; no pair can match.
    case outOfWindow(reason: String)
    /// Inside the window, but this exact pair is not recorded.
    /// The channel fails closed: an unrecorded pair must not
    /// reach backend setup.
    case unknownPair(productType: String, osBuild: String)
}

enum KernelProfileGate {
    /// Recorded pairs. The verified rows are the backend's own
    /// hardware-validation table. The unverified rows are pairs
    /// a downstream support matrix (Cyanide SUPPORT-MATRIX,
    /// generated from its backend allowlist) lists as Supported
    /// with an on-device test confirmation (Tested = yes): real
    /// measurements, but taken against a different, newer
    /// backend core, so they are recorded as unverified here —
    /// this backend has not run them. Pairs the matrix lists as
    /// Supported without a test confirmation are deliberately
    /// NOT recorded: an allowlist entry is not a measurement,
    /// and this table does not pad itself with inferred pairs.
    static let profiles: [KernelDeviceProfile] = [
        KernelDeviceProfile(productType: "iPad16,1", osBuild: "24B156",
                            grade: .verified,
                            note: "iPad mini (A17 Pro), iOS 27.2.1"),
        KernelDeviceProfile(productType: "iPhone12,1", osBuild: "24B156",
                            grade: .verified,
                            note: "iPhone 11, iOS 27.2.1"),
        KernelDeviceProfile(productType: "iPhone12,3", osBuild: "24B156",
                            grade: .verified,
                            note: "iPhone 11 Pro, iOS 27.2.1"),
        KernelDeviceProfile(productType: "iPhone12,5", osBuild: "24B156",
                            grade: .verified,
                            note: "iPhone 11 Pro Max, iOS 27.2.1"),
        KernelDeviceProfile(productType: "iPhone12,8", osBuild: "24A446",
                            grade: .verified,
                            note: "iPhone SE (2nd generation), iOS 27.0.1"),
        KernelDeviceProfile(productType: "iPhone12,8", osBuild: "24B156",
                            grade: .verified,
                            note: "iPhone SE (2nd generation), iOS 27.2.1"),
        KernelDeviceProfile(productType: "iPhone19,2", osBuild: "24A446",
                            grade: .verified,
                            note: "iPhone 18 Pro, iOS 27.0.1"),
        KernelDeviceProfile(productType: "iPhone19,4", osBuild: "24A94425",
                            grade: .verified,
                            note: "iPhone Duo, iOS 27.1"),
        KernelDeviceProfile(productType: "iPhone18,4", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPhone Air, iOS 27.0.1 — downstream matrix lists this pair Supported with an on-device test confirmation (Cyanide SUPPORT-MATRIX, Tested = yes; also confirmed by a downstream PR tester), but that test ran on a newer backend core, not this one"),
        // Downstream-measured pairs (Cyanide SUPPORT-MATRIX:
        // Supported, Tested = yes), recorded 2027-01-01. All
        // unverified for this backend; see the table comment.
        KernelDeviceProfile(productType: "iPad13,17", osBuild: "24A437",
                            grade: .unverified,
                            note: "iPad Air (M3), iOS 27.0 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone13,1", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPhone 12 mini, iOS 27.0.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone16,1", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPhone 15 Pro, iOS 27.0.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone14,3", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPhone 13 Pro Max, iOS 27.0.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone13,4", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPhone 12 Pro Max, iOS 27.0.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPad13,17", osBuild: "24A446",
                            grade: .unverified,
                            note: "iPad Air (M3), iOS 27.0.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone16,1", osBuild: "24B156",
                            grade: .unverified,
                            note: "iPhone 15 Pro, iOS 27.2.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone18,4", osBuild: "24B156",
                            grade: .unverified,
                            note: "iPhone Air, iOS 27.2.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
        KernelDeviceProfile(productType: "iPhone14,7", osBuild: "24B156",
                            grade: .unverified,
                            note: "iPhone 14, iOS 27.2.1 — downstream matrix: Supported, Tested = yes (newer backend core)"),
    ]

    static func profile(productType: String, osBuild: String) -> KernelDeviceProfile? {
        profiles.first { $0.productType == productType && $0.osBuild == osBuild }
    }

    /// The window check runs on the marketing version: the
    /// channel exists only on iOS 27.0 through 27.2.1.
    static func inWindow(osVersion: String?) -> Bool {
        guard let osVersion else { return false }
        let parts = osVersion.split(separator: ".").map { Int($0) ?? -1 }
        guard parts.count >= 2, parts[0] == 27 else { return false }
        let minor = parts[1]
        let patch = parts.count >= 3 ? parts[2] : 0
        if minor < 0 || minor > 2 { return false }
        if minor == 2 && patch > 1 { return false }
        return true
    }

    static func verdict(productType: String?, osBuild: String?,
                        osVersion: String?) -> KernelProfileVerdict {
        guard let productType, let osBuild else {
            return .outOfWindow(reason: LilaCopy.localized(
                "读不到这台设备的机型或系统构建号，无法核对内核通道画像。",
                "This device's model or OS build could not be read, so no kernel-channel profile can be matched."))
        }
        guard inWindow(osVersion: osVersion) else {
            return .outOfWindow(reason: LilaCopy.localized(
                "内核通道只存在于 iOS 27.0–27.2.1：这个系统版本不在窗口内，通道起不来。",
                "The kernel channel exists only on iOS 27.0–27.2.1; this system version is outside that window."))
        }
        if let match = profile(productType: productType, osBuild: osBuild) {
            return .match(match)
        }
        return .unknownPair(productType: productType, osBuild: osBuild)
    }
}
