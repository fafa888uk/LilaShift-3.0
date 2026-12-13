// SPDX-License-Identifier: GPL-3.0-only
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

enum WiFiSharingCode {
    static func encode(ssid: String, password: String, open: Bool, hidden: Bool) -> String? {
        guard (1...32).contains(ssid.utf8.count), !ssid.contains(where: \.isNewline),
              !ssid.utf8.contains(0), open || ((8...63).contains(password.utf8.count) ||
                (password.utf8.count == 64 && password.allSatisfy(\.isHexDigit))),
              open || (!password.contains(where: \.isNewline) && !password.utf8.contains(0)) else { return nil }
        func escaped(_ value: String) -> String {
            var text = ""
            for character in value {
                if "\\;,:\"".contains(character) { text.append("\\") }
                text.append(character)
            }
            return text
        }
        var text = "WIFI:T:\(open ? "nopass" : "WPA");S:\(escaped(ssid));"
        if !open { text += "P:\(escaped(password));" }
        if hidden { text += "H:true;" }
        return text + ";"
    }

    static func render(_ value: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.correctionLevel = "M"
        filter.message = Data(value.utf8)
        let transform = CGAffineTransform(scaleX: 10, y: 10)
        guard let output = filter.outputImage?.transformed(by: transform),
              let code = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: code)
    }
}

struct WiFiSharingView: View {
    @State private var ssid = ""
    @State private var password = ""
    @State private var open = false
    @State private var hidden = false
    @State private var code: UIImage?
    @State private var invalid = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured

    var body: some View {
        Form {
            Section {
                TextField(AL("wifi.ssid"), text: $ssid)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Toggle(AL("wifi.open"), isOn: $open)
                if !open { SecureField(AL("wifi.password"), text: $password) }
                Toggle(AL("wifi.hidden"), isOn: $hidden)
                Button(AL("wifi.make")) {
                    code = WiFiSharingCode.encode(ssid: ssid, password: password, open: open, hidden: hidden)
                        .flatMap(WiFiSharingCode.render)
                    invalid = code == nil
                }.disabled(captured || phase != .active || ssid.isEmpty)
                if invalid { Text(AL("wifi.invalid")).font(.footnote) }
            } footer: { Text(AL("wifi.privacy")) }
            if let code, phase == .active, !captured {
                Section {
                    Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 320).padding(40).background(.white)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text(AL("wifi.title"))).privacySensitive()
                    Button(AL("wifi.clear")) { clear() }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaColors.lightBackground)
        .navigationTitle(AL("wifi.title"))
        .onChange(of: ssid) { _, _ in invalidate() }
        .onChange(of: password) { _, _ in invalidate() }
        .onChange(of: hidden) { _, _ in invalidate() }
        .onChange(of: open) { _, _ in password = ""; invalidate() }
        .onChange(of: phase) { _, value in if value != .active { clear() } }
        .onChange(of: captured) { _, value in if value { clear() } }
        .onDisappear { clear() }
    }

    private func invalidate() { code = nil; invalid = false }
    private func clear() { password = ""; ssid = ""; invalidate() }
}
