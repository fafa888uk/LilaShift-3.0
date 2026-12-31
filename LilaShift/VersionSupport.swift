// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum VersionSupport {
    // Supported OS range per the public support statement: iOS 26.0–27.4 Beta.
    // This is a display label only, never a hard gate: whether a capability
    // actually works is decided by runtime probes on the device, not by this
    // version check (capabilities inside the range can still be unavailable,
    // and the range must not be used to block a device outright).
    static let range = "iOS 26.0–27.4 Beta"

    static func contains(_ version: OperatingSystemVersion) -> Bool {
        switch version.majorVersion {
        case 26:
            return true
        case 27:
            return version.minorVersion <= 4
        default:
            return false
        }
    }
    static var current: Bool { contains(ProcessInfo.processInfo.operatingSystemVersion) }
    static var label: String { L(current ? "Supported" : "Unsupported") }
}
