// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelProfileGate.swift
//  LilaShift
//
//  The device/build gate for the experimental kernel channel.
//  The only hard gate is the system window, judged on the
//  runtime-measured OS version: any device whose system is
//  iOS 27.0–27.2.1 may open the channel (user directive,
//  2027-01-01: a supported system is enough to open). The
//  recorded (product type, OS build) pair table below is an
//  annotation layer, never a gate: a recorded pair means this
//  combination has measurement records behind it (graded
//  .verified when this backend hardware-verified it,
//  .unverified when the measurement ran elsewhere), and an
//  unrecorded pair inside the window is labelled untested —
//  shown as such, but never blocked from opening.
//
//  The window itself is a hard fact of the channel: the
//  underlying issue is fixed from iOS 27.3 beta 1 (24C5037i),
//  and iOS 26.x / 18.x are not affected at all, so a system
//  outside iOS 27.0–27.2.1 is out of window and the channel
//  stays closed there, with the reason stated.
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
    /// Inside the supported window: the channel may be opened.
    /// `profile` is annotation only — the recorded pair when
    /// this exact device/build combination has measurement
    /// records, nil when it does not. A nil profile is labelled
    /// untested at the surface; it never blocks opening.
    case inWindow(profile: KernelDeviceProfile?)
    /// Outside the channel's system window (or the OS version
    /// could not be read, so window membership cannot be
    /// established): the channel cannot run here.
    case outOfWindow(reason: String)

    /// The recorded pair behind this verdict, when one exists.
    /// Annotation only; nil both out of window and for an
    /// in-window pair that was never recorded.
    var matchedProfile: KernelDeviceProfile? {
        if case .inWindow(let profile) = self { return profile }
        return nil
    }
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

    /// The window is judged on the OS version alone: the
    /// device/build pair only feeds the annotation lookup, so
    /// an unreadable model or build degrades the annotation to
    /// "untested", never the verdict to "closed".
    static func verdict(productType: String?, osBuild: String?,
                        osVersion: String?) -> KernelProfileVerdict {
        guard let osVersion else {
            return .outOfWindow(reason: LilaCopy.localized(
                "读不到这台设备的系统版本，无法确认它是否在内核通道的支持范围内（iOS 27.0–27.2.1）。",
                "This device's OS version could not be read, so it cannot be confirmed inside the kernel channel's supported range (iOS 27.0–27.2.1)."))
        }
        guard inWindow(osVersion: osVersion) else {
            return .outOfWindow(reason: LilaCopy.localized(
                "当前系统不在内核通道的支持范围内：通道支持 iOS 27.0–27.2.1，这个版本不在范围内，无法开启。",
                "This system is outside the kernel channel's supported range: the channel supports iOS 27.0–27.2.1, this version is outside that range, and the channel cannot open."))
        }
        let matched = productType.flatMap { type in
            osBuild.flatMap { profile(productType: type, osBuild: $0) }
        }
        return .inWindow(profile: matched)
    }
}
