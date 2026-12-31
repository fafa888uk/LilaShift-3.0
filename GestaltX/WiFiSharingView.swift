// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation
import CoreImage
import CoreLocation
import NetworkExtension
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

enum WiFiSharingCode {
    static func validName(_ ssid: String) -> Bool {
        (1...32).contains(ssid.utf8.count) && !ssid.contains(where: \.isNewline) && !ssid.utf8.contains(0)
    }

    static func encode(ssid: String, password: String, open: Bool, hidden: Bool) -> String? {
        guard validName(ssid), open || ((8...63).contains(password.utf8.count) ||
                (password.utf8.count == 64 && password.allSatisfy { $0.isASCII && $0.isHexDigit })),
              open || (!password.contains(where: \.isNewline) && !password.utf8.contains(0)) else { return nil }
        func escaped(_ value: String) -> String {
            var text = ""
            for scalar in value.unicodeScalars {
                if "\\;,:\"".unicodeScalars.contains(scalar) { text.append("\\") }
                text.unicodeScalars.append(scalar)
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
        guard let output = filter.outputImage?.transformed(by: transform) else { return nil }
        // The shared image must include its own quiet zone, independent of screen padding.
        let bounds = output.extent.insetBy(dx: -40, dy: -40)
        let white = CIImage(color: .white).cropped(to: bounds)
        guard let code = CIContext().createCGImage(output.composited(over: white), from: bounds) else { return nil }
        return UIImage(cgImage: code)
    }
}

struct WiFiCurrentNetwork: Equatable, Sendable {
    let name: String
    let open: Bool?
    static let entitlement = "com.apple.developer.networking.wifi-info"

    init?(name: String, security: NEHotspotNetworkSecurityType) {
        guard WiFiSharingCode.validName(name) else { return nil }
        self.name = name
        switch security {
        case .open: open = true
        case .personal: open = false
        default: open = nil // Enterprise, WEP and unknown must never become "open".
        }
    }

    static func grant(in signed: [String: Any]?) -> Bool? {
        if let value = GXEntitlementsReader.effectiveEntitlementValue(forKey: entitlement) as? Bool {
            return value
        }
        return signed.map { $0[entitlement] as? Bool ?? false }
    }

    static func installedGrant() -> Bool? {
        if let effective = grant(in: nil) { return effective }
        guard let executable = Bundle.main.executableURL,
              let data = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return nil }
        return grant(in: GXEntitlementsReader.entitlements(inMachOData: data) as? [String: Any])
    }

    static func fetch() async -> WiFiCurrentNetwork? {
        await withCheckedContinuation { continuation in
            NEHotspotNetwork.fetchCurrent { network in
                continuation.resume(returning: network.flatMap {
                    WiFiCurrentNetwork(name: $0.ssid, security: $0.securityType)
                })
            }
        }
    }
}

struct WiFiShareDraft: Equatable {
    var ssid = ""
    var password = ""
    var open = false
    var hidden = false

    static func ==(lhs: Self, rhs: Self) -> Bool {
        lhs.ssid.utf8.elementsEqual(rhs.ssid.utf8) && lhs.password.utf8.elementsEqual(rhs.password.utf8)
            && lhs.open == rhs.open && lhs.hidden == rhs.hidden
    }

    var payload: String? {
        WiFiSharingCode.encode(ssid: ssid, password: password, open: open, hidden: hidden)
    }

    mutating func use(_ current: WiFiCurrentNetwork, replacing: Bool) {
        guard let isOpen = current.open, replacing || self == Self() else { return }
        self = Self(ssid: current.name, password: "", open: isOpen, hidden: false)
    }
}

@MainActor
private final class WiFiLocationAccess: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var change = UUID()
    private let manager = CLLocationManager()
    override init() {
        super.init()
        manager.delegate = self
    }

    var mayRequest: Bool { manager.authorizationStatus == .notDetermined }
    var needsSettings: Bool {
        switch manager.authorizationStatus {
        case .denied, .restricted: return true
        case .authorizedAlways, .authorizedWhenInUse: return manager.accuracyAuthorization == .reducedAccuracy
        default: return false
        }
    }
    func request() {
        if mayRequest { manager.requestWhenInUseAuthorization() }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.change = UUID() }
    }
}

struct WiFiSharingView: View {
    @StateObject private var access = WiFiLocationAccess()
    @State private var draft = WiFiShareDraft()
    @State private var current: WiFiCurrentNetwork?
    @State private var signedGrant: Bool?
    @State private var checking = false
    @State private var refresh = UUID()
    @State private var renderID: UUID?
    @State private var code: UIImage?
    @State private var invalid = false
    @FocusState private var editing: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured

    private func t(_ zh: String, _ en: String) -> String { LilaCopy.localized(zh, en) }
    private var visible: Bool { phase == .active && !captured }
    private struct Lookup: Equatable {
        var visible: Bool
        var authorization: UUID
        var refresh: UUID
    }
    private var lookup: Lookup { Lookup(visible: visible, authorization: access.change, refresh: refresh) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if visible {
                        statusCard
                        if let code { shareCard(code).id("wifi-qr") }
                        editor
                    } else {
                        Label(t("已隐藏网络资料", "Network details hidden"), systemImage: "eye.slash.fill")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .privacySensitive()
            }
            .onChange(of: code != nil) { _, hasCode in
                if hasCode { proxy.scrollTo("wifi-qr", anchor: .top) }
            }
        }
        .lilaPageBackground()
        .navigationTitle(AL("wifi.title"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .task(id: lookup) { await detect() }
        .task(id: renderID) { await makeCode() }
        .onChange(of: draft) { _, _ in invalidate() }
        .onChange(of: visible) { _, active in if !active { clear() } }
        .onDisappear { clear() }
    }

    private var statusCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(t("当前 Wi-Fi", "Current Wi-Fi"), systemImage: "wifi").font(.headline)
                    Spacer()
                    if checking { ProgressView() }
                    else {
                        Button { refresh = UUID() } label: {
                            Label(t("重新识别", "Refresh"), systemImage: "arrow.clockwise")
                        }
                        .font(.subheadline)
                    }
                }
                if let current {
                    Text(verbatim: current.name).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    if let open = current.open {
                        Label(open ? AL("wifi.open") : t("个人网络 · 请填写密码", "Personal network · Enter password"),
                              systemImage: open ? "lock.open" : "lock.fill")
                        if !draft.ssid.utf8.elementsEqual(current.name.utf8) || draft.open != open {
                            Button(t("使用当前网络并清空旧密码", "Use this network and clear the old password")) {
                                draft.use(current, replacing: true)
                            }
                        }
                    } else {
                        Text(t("此网络的安全类型不适合普通密码二维码，请勿按开放网络分享。",
                               "This network is not a standard personal network. Do not share it as an open network."))
                    }
                } else if !checking {
                    fallback
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var fallback: some View {
        if signedGrant == false {
            Text(t("当前安装包未包含 Wi-Fi 信息权限，可直接手动填写。无需开启定位。",
                   "This build lacks Wi-Fi Information access. Enter the name manually; no location permission is needed."))
        } else if signedGrant == true && access.mayRequest {
            Text(t("未读到名称。确认已连接 Wi-Fi，或允许使用期间的精确定位以识别名称。也可手动填写。",
                   "Check your connection, allow precise location while in use to read the name, or enter it manually."))
            Button(t("允许定位以识别名称", "Allow location for the network name")) { access.request() }
        } else if signedGrant == true && access.needsSettings {
            Text(t("检查系统定位与精确位置权限，或手动填写。", "Check precise location access or enter the name manually."))
            Button(t("打开系统设置", "Open Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } else {
            Text(t("未读到 Wi-Fi 名称。请确认连接后重试，或手动填写。", "No Wi-Fi name returned. Check the connection or enter it manually."))
        }
    }

    private var editor: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Label(t("网络资料", "Network details"), systemImage: "qrcode").font(.headline)
                TextField(AL("wifi.ssid"), text: Binding(get: { draft.ssid }, set: { value in
                    if !draft.ssid.utf8.elementsEqual(value.utf8) {
                        draft = WiFiShareDraft(ssid: value)
                    }
                }))
                .autocorrectionDisabled().textInputAutocapitalization(.never).focused($editing)
                .textFieldStyle(.roundedBorder)
                Toggle(AL("wifi.open"), isOn: Binding(get: { draft.open }, set: { value in
                    draft.password = ""
                    draft.open = value
                }))
                if !draft.open {
                    SecureField(AL("wifi.password"), text: $draft.password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($editing).textFieldStyle(.roundedBorder)
                    Text(t("紫序仅读取网络名称和安全类型，不读取系统保存的密码。",
                           "Only the name and security type are read, never saved passwords."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Toggle(AL("wifi.hidden"), isOn: $draft.hidden)
                if invalid { Text(AL("wifi.invalid")).font(.footnote).foregroundStyle(LilaColors.error) }
                if securityMismatch {
                    Text(t("安全类型与当前网络不符，请核对网络信息。", "Check the security type of the current network."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if code == nil {
                    Button {
                        editing = false
                        renderID = UUID()
                    } label: {
                        if renderID == nil { Label(AL("wifi.make"), systemImage: "qrcode") }
                        else { ProgressView() }
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                    .disabled(draft.ssid.isEmpty || checking || renderID != nil || securityMismatch)
                }
                if !checking && code == nil && draft != WiFiShareDraft() {
                    Button(AL("wifi.clear"), role: .destructive) { clear() }
                }
                Text(AL("wifi.privacy")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var securityMismatch: Bool {
        guard let current, draft.ssid.utf8.elementsEqual(current.name.utf8) else { return false }
        return draft.open != current.open
    }

    private func shareCard(_ code: UIImage) -> some View {
        let image = Image(uiImage: code)
        return LilaGlassCard {
            VStack(spacing: 12) {
                image.interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 320)
                    .accessibilityLabel(Text(AL("wifi.title")))
                Text(verbatim: draft.ssid).font(.headline)
                Text(t("仅发给可信的人，收到图片的人可读取其中的网络资料。",
                       "Share only with trusted people. Anyone with this image can read the network details."))
                    .font(.footnote).foregroundStyle(.secondary)
                ShareLink(item: image, preview: SharePreview(AL("wifi.title"), image: Image(systemName: "wifi"))) {
                    Label(t("分享二维码", "Share QR code"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(LilaAuroraPrimaryButtonStyle())
                Button(AL("wifi.clear"), role: .destructive) { clear() }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func detect() async {
        guard visible else { return }
        let request = lookup
        checking = true
        current = nil
        invalidate()
        let grant = await Task.detached(priority: .userInitiated) { WiFiCurrentNetwork.installedGrant() }.value
        guard !Task.isCancelled, request == lookup else { return }
        signedGrant = grant
        var result: WiFiCurrentNetwork?
        if grant != false {
            result = try? await AsyncWorkDeadline.run(seconds: 4) { await WiFiCurrentNetwork.fetch() }
        }
        guard !Task.isCancelled, request == lookup else { return }
        current = result
        checking = false
        if let result { draft.use(result, replacing: false) }
        if securityMismatch { invalidate() }
    }

    private func makeCode() async {
        guard let id = renderID else { return }
        defer { if renderID == id { renderID = nil } }
        guard visible, !securityMismatch, let value = draft.payload else { invalid = true; return }
        let image = await Task.detached(priority: .userInitiated) { WiFiSharingCode.render(value) }.value
        guard !Task.isCancelled, renderID == id, visible, !securityMismatch,
              draft.payload?.utf8.elementsEqual(value.utf8) == true else { return }
        code = image
        invalid = image == nil
    }

    private func invalidate() { renderID = nil; code = nil; invalid = false }
    private func clear() {
        editing = false
        draft = WiFiShareDraft()
        current = nil
        checking = false
        invalidate()
    }
}
