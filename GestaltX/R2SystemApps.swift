// SPDX-License-Identifier: GPL-3.0-only
//
//  R2SystemApps.swift
//  Checklist 191: entry points for hidden built-in system apps.
//
//  Two actions per app: open it directly (launching ignores the
//  hidden flag, which only affects the Home Screen icon list),
//  and add a launcher icon to the Home Screen through the same
//  WebClip mechanism the icon-theme tool uses (checklist 166) —
//  a native icon is not possible because the hidden flag lives
//  in the sealed system bundle. Clips created from this page are
//  recorded in this page's own registry so their source stays
//  distinguishable from icon-theme clips, and adding is refused
//  when a clip for the same bundle ID already exists.

import Combine
import SwiftUI
import UIKit
import Foundation

struct R2SystemApp: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let tintHex: UInt32
    var bundleID: String { id }
}

struct R2SystemAppGroup: Identifiable {
    let title: String
    let apps: [R2SystemApp]
    var id: String { title }
}

enum R2SystemAppCatalog {
    static let groups: [R2SystemAppGroup] = [
        R2SystemAppGroup(title: "Diagnostics & Engineering", apps: [
            .init(id: "com.apple.Diagnostics", name: "Diagnostics", symbol: "stethoscope", tintHex: 0xFF3B30),
            .init(id: "com.apple.DiagnosticsReporter", name: "Diagnostics Reporter", symbol: "doc.text.magnifyingglass", tintHex: 0xFF9500),
            .init(id: "com.apple.FTMInternal", name: "Field Test", symbol: "antenna.radiowaves.left.and.right", tintHex: 0x0A84FF),
            .init(id: "com.apple.EnhancedLogging", name: "Enhanced Logging", symbol: "text.alignleft", tintHex: 0x8E8E93),
            .init(id: "com.apple.appleseed.FeedbackAssistant", name: "Feedback Assistant", symbol: "exclamationmark.bubble.fill", tintHex: 0x5856D6),
            .init(id: "com.apple.Batteries", name: "Batteries", symbol: "battery.100", tintHex: 0x34C759),
            .init(id: "com.apple.printcenter", name: "Print Center", symbol: "printer.fill", tintHex: 0x8E8E93),
        ]),
        R2SystemAppGroup(title: "CarPlay", apps: [
            .init(id: "com.apple.CarPlayApp", name: "CarPlay", symbol: "car.fill", tintHex: 0x0A84FF),
            .init(id: "com.apple.CarPlaySettings", name: "CarPlay Settings", symbol: "gearshape.fill", tintHex: 0x8E8E93),
            .init(id: "com.apple.CarClimate", name: "Climate", symbol: "fanblades.fill", tintHex: 0x32ADE6),
            .init(id: "com.apple.CarCharge", name: "Charge", symbol: "bolt.fill", tintHex: 0x34C759),
            .init(id: "com.apple.CarClosures", name: "Closures", symbol: "lock.fill", tintHex: 0x8E8E93),
            .init(id: "com.apple.CarTirePressure", name: "Tire Pressure", symbol: "gauge", tintHex: 0xFF9500),
            .init(id: "com.apple.CarTrip", name: "Trip", symbol: "map.fill", tintHex: 0x30D158),
            .init(id: "com.apple.CarRadio", name: "Media", symbol: "radio.fill", tintHex: 0xFF2D55),
            .init(id: "com.apple.CarCamera", name: "Camera", symbol: "camera.fill", tintHex: 0x5E5CE6),
            .init(id: "com.apple.AutoSettings", name: "Vehicle", symbol: "car.2.fill", tintHex: 0x64D2FF),
        ]),
        R2SystemAppGroup(title: "Setup & Utilities", apps: [
            .init(id: "com.apple.purplebuddy", name: "Setup", symbol: "sparkles", tintHex: 0x0A84FF),
            .init(id: "com.apple.tips", name: "Tips", symbol: "lightbulb.fill", tintHex: 0xFFB300),
            .init(id: "com.apple.Magnifier", name: "Magnifier", symbol: "plus.magnifyingglass", tintHex: 0x8E8E93),
            .init(id: "com.apple.BarcodeScanner", name: "Code Scanner", symbol: "qrcode.viewfinder", tintHex: 0x1C1C1E),
            .init(id: "com.apple.SafetyMonitorApp", name: "Check In", symbol: "checkmark.shield.fill", tintHex: 0x34C759),
            .init(id: "com.apple.NewDeviceOutreachApp", name: "Coverage Details", symbol: "checkmark.seal.fill", tintHex: 0xFF9500),
            .init(id: "com.apple.Migration", name: "Transfer to Android", symbol: "arrow.left.arrow.right", tintHex: 0x30D158),
            .init(id: "com.apple.SupportFlow", name: "Step-by-Step Help", symbol: "questionmark.circle.fill", tintHex: 0x0A84FF),
        ]),
        R2SystemAppGroup(title: "System", apps: [
            .init(id: "com.apple.PosterBoard", name: "PosterBoard", symbol: "photo.on.rectangle.angled", tintHex: 0x5E5CE6),
            .init(id: "com.apple.Spotlight", name: "Spotlight", symbol: "magnifyingglass", tintHex: 0x8E8E93),
            .init(id: "com.apple.ScreenTimeWidgetApplication", name: "Screen Time", symbol: "hourglass", tintHex: 0x5856D6),
            .init(id: "com.apple.family", name: "Family", symbol: "person.2.fill", tintHex: 0x34C759),
            .init(id: "com.apple.FinanceStub", name: "Wallet", symbol: "wallet.pass.fill", tintHex: 0x1C1C1E),
            .init(id: "com.apple.icq", name: "iCloud+", symbol: "icloud.fill", tintHex: 0x32ADE6),
        ]),
        R2SystemAppGroup(title: "Media & Intelligence", apps: [
            .init(id: "com.apple.AdaptiveMusicApp", name: "Ambient Music", symbol: "music.note", tintHex: 0xFF2D55),
            .init(id: "com.apple.musicrecognition", name: "Music Recognition", symbol: "waveform", tintHex: 0x0066FF),
            .init(id: "com.apple.ShazamEventsApp", name: "Shazam Events", symbol: "music.mic", tintHex: 0x0066FF),
            .init(id: "com.apple.VisualIntelligenceCamera", name: "Visual Intelligence", symbol: "camera.viewfinder", tintHex: 0x5E5CE6),
            .init(id: "com.apple.Jellyfish", name: "Memoji", symbol: "face.smiling.fill", tintHex: 0xFFB300),
        ]),
        R2SystemAppGroup(title: "Accessibility", apps: [
            .init(id: "com.apple.accessibility.AccessibilityReader", name: "Accessibility Reader", symbol: "text.book.closed.fill", tintHex: 0x0A84FF),
            .init(id: "com.apple.HearingApp", name: "Hearing", symbol: "ear.fill", tintHex: 0xFF375F),
            .init(id: "com.apple.commandandcontrol", name: "Voice Control", symbol: "mic.fill", tintHex: 0x5856D6),
        ]),
        R2SystemAppGroup(title: "Developer & Internal", apps: [
            .init(id: "com.apple.DemoApp", name: "Demo", symbol: "megaphone.fill", tintHex: 0xFF9F0A),
            .init(id: "com.apple.PreviewShell", name: "Xcode Previews", symbol: "hammer.fill", tintHex: 0x0A84FF),
            .init(id: "com.apple.sidecar", name: "Sidecar", symbol: "ipad", tintHex: 0x64D2FF),
            .init(id: "com.apple.NanoUniverse.AegirProxyApp", name: "Astronomy Wallpaper", symbol: "moon.stars.fill", tintHex: 0x5E5CE6),
        ]),
    ]
}

enum R2SystemAppsStore {
    /// Bundle IDs this page has already placed on the Home Screen.
    /// Kept apart from the icon-theme records so the two clip
    /// sources stay distinguishable.
    private static let registryKey = "LilaShift.systemApps.clips.v1"
    static var addedBundleIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: registryKey) ?? [])
    }
    static func markAdded(_ bundleID: String) {
        var ids = addedBundleIDs
        ids.insert(bundleID)
        UserDefaults.standard.set(Array(ids).sorted(), forKey: registryKey)
    }

    /// True when any Home Screen clip already targets this bundle
    /// ID — either one this page added or an icon-theme record.
    static func clipExists(for bundleID: String) -> Bool {
        if addedBundleIDs.contains(bundleID) { return true }
        return IconThemeStore.shared.loadRecords().contains { $0.bundleID == bundleID }
    }

    /// Renders a rounded SF Symbol tile as the clip icon PNG.
    static func iconPNG(symbol: String, tintHex: UInt32, size: CGFloat = 180) -> Data {
        let tint = UIColor(red: CGFloat((tintHex >> 16) & 0xFF) / 255,
                           green: CGFloat((tintHex >> 8) & 0xFF) / 255,
                           blue: CGFloat(tintHex & 0xFF) / 255, alpha: 1)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let image = renderer.image { _ in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            tint.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: size * 0.225).fill()
            let config = UIImage.SymbolConfiguration(pointSize: size * 0.46, weight: .semibold)
            if let symbolImage = UIImage(systemName: symbol, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let s = symbolImage.size
                symbolImage.draw(in: CGRect(x: (size - s.width) / 2, y: (size - s.height) / 2,
                                            width: s.width, height: s.height))
            }
        }
        return image.pngData() ?? Data()
    }
}

@MainActor
final class R2SystemAppsModel: ObservableObject {
    @Published var busy = false
    @Published var status: String?
    @Published var customBundle = ""
    @Published var customName = ""

    /// Launches any app by bundle ID through the application
    /// workspace; the hidden flag only affects the icon list.
    func open(_ bundleID: String) {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        let workspaceClass = objc_getClass("LSApplicationWorkspace") as? NSObject
        let workspace = workspaceClass?.perform(Selector(("defaultWorkspace")))?.takeUnretainedValue()
        _ = workspace?.perform(Selector(("openApplicationWithBundleID:")), with: id)
    }

    func addToHomeScreen(_ app: R2SystemApp) {
        addToHomeScreen(bundleID: app.bundleID, name: app.name, symbol: app.symbol, tintHex: app.tintHex)
    }

    func addToHomeScreen(bundleID: String, name: String, symbol: String, tintHex: UInt32) {
        guard !busy else { return }
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.contains(".") else {
            status = LilaCopy.localized("请输入有效的 Bundle ID。", "Enter a valid bundle ID.")
            return
        }
        if R2SystemAppsStore.clipExists(for: id) {
            status = LilaCopy.localized("主屏幕上已有这个 App 的图标，未重复添加。",
                                         "A Home Screen icon for this app already exists; not adding another.")
            return
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? id : name
        busy = true
        Task {
            let png = R2SystemAppsStore.iconPNG(symbol: symbol.isEmpty ? "app" : symbol, tintHex: tintHex)
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("添加主屏幕图标", "Add Home Screen Icon"), seconds: 30) {
                _ = try IconThemeStore.shared.apply(
                    bundleID: id, title: title, iconPNG: png, hideOriginal: false,
                    log: { _ in })
            }
            busy = false
            switch result {
            case .success:
                R2SystemAppsStore.markAdded(id)
                status = LilaCopy.localized("已添加到主屏幕，刷新桌面后可见。",
                                             "Added to the Home Screen. Refresh SpringBoard to see it.")
            case .failure(let error):
                status = error.localizedDescription
            }
        }
    }
}

struct R2SystemAppsView: View {
    @StateObject private var model = R2SystemAppsModel()
    @State private var query = ""

    private var filteredGroups: [R2SystemAppGroup] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return R2SystemAppCatalog.groups }
        return R2SystemAppCatalog.groups.compactMap { group in
            let hits = group.apps.filter {
                $0.name.localizedCaseInsensitiveContains(term)
                    || $0.bundleID.localizedCaseInsensitiveContains(term)
            }
            return hits.isEmpty ? nil : R2SystemAppGroup(title: group.title, apps: hits)
        }
    }

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Text(LilaCopy.localized(
                    "这些是被隐藏、不出现在主屏幕的内置 App。打开可直接启动；添加到主屏幕会生成一个启动图标（与图标主题同一机制，来源单独标记，重复添加会被拦下）。原生图标无法生成，因为隐藏标记在只读系统分区里。添加后刷新桌面可见。",
                    "Built-in apps hidden from the Home Screen. Open launches one directly. Add to Home Screen creates a launcher icon through the same mechanism as icon themes, recorded under its own source and never duplicated. A native icon is not possible because the hidden flag lives in the sealed system volume. Refresh SpringBoard after adding."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(filteredGroups) { group in
                Section(group.title) {
                    ForEach(group.apps) { app in
                        HStack {
                            Image(systemName: app.symbol)
                                .font(.title3)
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(Color(red: Double((app.tintHex >> 16) & 0xFF) / 255,
                                                  green: Double((app.tintHex >> 8) & 0xFF) / 255,
                                                  blue: Double(app.tintHex & 0xFF) / 255))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.headline)
                                Text(app.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button { model.open(app.bundleID) } label: {
                                Image(systemName: "arrow.up.forward.app").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(LilaCopy.localized("打开", "Open"))
                            Button { model.addToHomeScreen(app) } label: {
                                Image(systemName: "plus.app").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(LilaCopy.localized("添加到主屏幕", "Add to Home Screen"))
                            .disabled(model.busy)
                        }
                    }
                }
            }
            Section {
                TextField("com.apple.PosterBoard", text: $model.customBundle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(LilaCopy.localized("名称（可选）", "Name (optional)"), text: $model.customName)
                    .autocorrectionDisabled()
                HStack {
                    Button(LilaCopy.localized("打开", "Open")) { model.open(model.customBundle) }
                        .disabled(model.customBundle.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    Button(LilaCopy.localized("添加到主屏幕", "Add to Home Screen")) {
                        model.addToHomeScreen(bundleID: model.customBundle, name: model.customName,
                                               symbol: "app.dashed", tintHex: 0x0A84FF)
                    }
                    .disabled(model.busy || model.customBundle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text(LilaCopy.localized("按 Bundle ID 添加任意 App", "Add Any App by Bundle ID"))
            }
        }
        .navigationTitle(LilaCopy.localized("系统 App 入口", "System Apps"))
        .searchable(text: $query, prompt: LilaCopy.localized("搜索系统 App", "Search system apps"))
        .overlay { if model.busy { ProgressView() } }
    }
}
