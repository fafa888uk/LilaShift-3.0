// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Standalone device identity source for the kernel lab app.
///
/// The channel layer reads the device identity through
/// `SystemDeviceIdentitySource`: the product type, the OS
/// version and the OS build. In the shipping app that type is
/// defined alongside the app's profiler stack and conforms to
/// its identity-source protocol; the lab app is deliberately
/// decoupled from that stack (the same reason it carries its
/// own `LilaCopy`), so it carries this small equivalent with
/// the same contract and the same readings. It does not adopt
/// the app-side protocol — that protocol belongs to the
/// profiler stack, and the channel layer only ever reads the
/// three properties below.
struct SystemDeviceIdentitySource: Sendable {
    var productType: String? {
        var name = utsname()
        guard uname(&name) == 0 else { return nil }
        let machine = withUnsafeBytes(of: name.machine) { raw in
            raw.withMemoryRebound(to: CChar.self) { String(cString: $0.baseAddress!) }
        }
        // A simulator reports its host CPU ("arm64"/"x86_64"), which is
        // not a product type. Only iPhone/iPad identifiers count.
        guard machine.hasPrefix("iPhone") || machine.hasPrefix("iPad") else { return nil }
        return machine
    }

    var osVersion: String? {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    var osBuild: String? {
        // "Version 27.0.1 (Build 23A344)" — the build is the parenthesised part.
        let text = ProcessInfo.processInfo.operatingSystemVersionString
        guard let open = text.firstIndex(of: "("), let close = text.firstIndex(of: ")"),
              open < close else { return nil }
        let build = text[text.index(after: open)..<close]
            .replacingOccurrences(of: "Build ", with: "")
            .trimmingCharacters(in: .whitespaces)
        return build.isEmpty ? nil : build
    }
}
