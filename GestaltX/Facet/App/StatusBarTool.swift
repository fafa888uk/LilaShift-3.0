// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarTool.swift
//

import SwiftUI
import UniformTypeIdentifiers

struct StatusBarTool: View {
    @State private var expanded = false
    @State private var presets: [StatusBarPreset] = StatusBarPresetStore.load()
    @State private var newPresetName = ""
    @State private var exportingSettings = false
    @State private var importingSettings = false
    @State private var transferMessage: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var light
    @EnvironmentObject private var model: StatusBarModel
    @EnvironmentObject private var app: FacetModuleModel

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text(model.config.carrierOn ? model.config.carrier : L("Carrier name"))
                        if model.config.secondaryCarrierOn { Text(model.config.secondaryCarrier) }
                    }.font(.caption.weight(.medium)).lineLimit(2).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button { expanded.toggle() } label: {
                        Capsule().fill(.black).frame(maxWidth: expanded ? 198 : 112)
                            .frame(height: expanded ? 68 : 33)
                            .overlay { if expanded { Image(systemName: "waveform").foregroundStyle(.white) } }
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LilaCopy.localized("切换灵动岛预览","Toggle island preview"))
                    .animation(reduceMotion || light ? nil : LilaAnimation.cardExpand, value: expanded)
                    Spacer(minLength: 4)
                    Image(systemName: "wifi")
                    Image(systemName: "battery.75percent")
                }
            } footer: {
                Text(LilaCopy.localized("仅为布局预览。点按黑色区域展开，实际外观取决于机型与系统。","Layout preview only. Tap the island to expand. Device and OS determine the actual result."))
            }
            Section {
                Toggle(L("Carrier name"), isOn: $model.config.carrierOn)
                if model.config.carrierOn {
                    TextField(L("Carrier text"), text: $model.config.carrier)
                        .textInputAutocapitalization(.never)
                }
                Toggle(L("Second SIM name"), isOn: $model.config.secondaryCarrierOn)
                if model.config.secondaryCarrierOn {
                    TextField(L("Carrier text"), text: $model.config.secondaryCarrier)
                        .textInputAutocapitalization(.never)
                }
                if model.usesArchive {
                    Toggle(LilaCopy.localized("主卡 SIM 徽章", "Primary SIM badge"), isOn: $model.config.carrierBadgeOn)
                    if model.config.carrierBadgeOn {
                        TextField(LilaCopy.localized("徽章文字（留空 = 隐藏徽章）", "Badge text (empty hides the badge)"), text: $model.config.carrierBadge)
                            .textInputAutocapitalization(.never)
                    }
                    Toggle(LilaCopy.localized("副卡 SIM 徽章", "Secondary SIM badge"), isOn: $model.config.secondaryCarrierBadgeOn)
                    if model.config.secondaryCarrierBadgeOn {
                        TextField(LilaCopy.localized("徽章文字（留空 = 隐藏徽章）", "Badge text (empty hides the badge)"), text: $model.config.secondaryCarrierBadge)
                            .textInputAutocapitalization(.never)
                    }
                }
                if model.usesArchive {
                    Picker(L("Network type"), selection: $model.config.cellularType) {
                        Text("5G").tag(10)
                        Text("5GA").tag(15)
                        Text("5G+").tag(11)
                        Text("5G UW").tag(12)
                        Text("5G UC").tag(13)
                        Text("5GE").tag(7)
                        Text("4G").tag(5)
                        Text("LTE").tag(6)
                        Text("LTE-A").tag(8)
                        Text("LTE+").tag(9)
                        Text("3G").tag(4)
                        Text("EDGE").tag(3)
                        Text("GPRS").tag(2)
                        Text("1x").tag(1)
                        Text(L("Satellite")).tag(14)
                        Text(L("None")).tag(0)
                    }
                }
            } header: {
                Text(L("Carrier"))
            }

            Section {
                Toggle(L("Clock text"), isOn: $model.config.timeOn)
                if model.config.timeOn {
                    TextField(L("Clock text"), text: $model.config.time)
                }
            }

            Section {
                Toggle(L("Breadcrumb text"), isOn: $model.config.breadcrumbOn)
                if model.config.breadcrumbOn {
                    TextField(L("Breadcrumb text"), text: $model.config.breadcrumb)
                        .textInputAutocapitalization(.never)
                }
            }

            Section {
                Toggle(L("Battery percentage"), isOn: $model.config.batteryOn)
                if model.config.batteryOn {
                    Stepper(value: $model.config.battery, in: 0...100) {
                        LabeledContent(L("Shown value"), value: "\(model.config.battery)%")
                    }
                }
            }

            Section {
                Toggle(L("Cellular bars"), isOn: $model.config.gsmOn)
                if model.config.gsmOn {
                    Stepper(value: $model.config.gsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.gsmBars)")
                    }
                }
                Toggle(L("Second SIM bars"), isOn: $model.config.secondaryGsmOn)
                if model.config.secondaryGsmOn {
                    Stepper(value: $model.config.secondaryGsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.secondaryGsmBars)")
                    }
                }
                Toggle(L("Wi-Fi bars"), isOn: $model.config.wifiOn)
                if model.config.wifiOn {
                    Stepper(value: $model.config.wifiBars, in: 0...3) {
                        LabeledContent(L("Bars"), value: "\(model.config.wifiBars)")
                    }
                }
            }

            if model.usesArchive {
                Section(L("Hide Icons")) {
                    Toggle(L("Hide VPN"), isOn: $model.config.hideVPN)
                    Toggle(L("Hide Location"), isOn: $model.config.hideLocation)
                    Toggle(L("Hide Rotation Lock"), isOn: $model.config.hideRotationLock)
                    Toggle(L("Hide Alarm"), isOn: $model.config.hideAlarm)
                    Toggle(L("Hide Silent Bell"), isOn: $model.config.hideRingerSilence)
                    Toggle(L("Hide Focus"), isOn: $model.config.hideQuietMode)
                    Toggle(L("Hide Bluetooth"), isOn: $model.config.hideBluetooth)
                    Toggle(L("Hide Wi-Fi"), isOn: $model.config.hideWiFi)
                    Toggle(L("Hide Cellular"), isOn: $model.config.hideCellular)
                    Toggle(L("Hide Battery"), isOn: $model.config.hideBattery)
                    Toggle(L("Hide Clock"), isOn: $model.config.hideClock)
                    Toggle(L("Hide Personal Hotspot"), isOn: $model.config.hideTethering)
                }
            }

            // Line I2: named presets (app-local JSON) + portable
            // settings transfer. Selecting a preset only loads it
            // into the editor; Apply still writes via StatusBarStore.
            Section {
                HStack {
                    TextField(LilaCopy.localized("预设名称", "Preset name"), text: $newPresetName).textInputAutocapitalization(.never)
                    Button(LilaCopy.localized("存为预设", "Save as Preset")) {
                        let name = newPresetName.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        do {
                            presets = try StatusBarPresetStore.add(name: name, config: model.config)
                            newPresetName = ""
                            transferMessage = LilaCopy.localized("预设已保存。", "Preset saved.")
                        } catch {
                            transferMessage = LilaCopy.localized("预设保存失败：", "Saving the preset failed: ") + error.localizedDescription
                        }
                    }.disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(presets) { preset in
                    HStack {
                        Button(preset.name) { model.config = preset.config }
                        Spacer()
                        Button(role: .destructive) {
                            do { presets = try StatusBarPresetStore.delete(id: preset.id) }
                            catch { transferMessage = LilaCopy.localized("预设删除失败：", "Deleting the preset failed: ") + error.localizedDescription }
                        } label: { Image(systemName: "trash") }
                    }
                }
            } header: { Text(L("Presets")) }

            Section {
                Button(LilaCopy.localized("导出设置", "Export Settings")) { exportingSettings = true }
                Button(LilaCopy.localized("导入设置", "Import Settings")) { importingSettings = true }
                if let transferMessage { Text(transferMessage).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(LilaCopy.localized("转移设置", "Transfer Settings")) } footer: {
                Text(LilaCopy.localized("把状态栏配置、命名预设与微调偏好导出为一个 JSON 文件（最大 2 MB）。导入会先校验整包，校验通过才写入。", "Exports the status bar configuration, named presets and tweak preferences as one JSON file (max 2 MB). Import validates the whole file before anything is written."))
            }

            Section {
                Button(role: .destructive) {
                    Task { await model.restoreOriginal() }
                } label: {
                    Label(L("Restore original status bar"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy)
            } footer: {
                if model.usesArchive {
                    Text(LilaCopy.localized(
                        "iOS 27 及以上恢复后必须重启设备，不能刷新 SpringBoard（注销）：注销会让系统把缓存里的旧状态栏覆盖写回，恢复会失效。",
                        "On iOS 27 and later, reboot after restoring — do not respring. A respring makes the system write its cached status bar override back, undoing the restore."))
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .fileExporter(isPresented: $exportingSettings,
                      document: (try? PortableSettingsCodec.exportData(statusBar: model.config, presets: presets)).map(PortableSettingsDocument.init(data:)),
                      contentType: .json, defaultFilename: "lilashift-settings") { result in
            if case .failure(let error) = result {
                transferMessage = LilaCopy.localized("导出失败：", "Export failed: ") + error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importingSettings, allowedContentTypes: [.json]) { result in
            if case .failure(let error) = result {
                transferMessage = LilaCopy.localized("导入失败：", "Import failed: ") + error.localizedDescription
            }
            if case .success(let url) = result {
                // Access is started once and always balanced by
                // the defer, including the read-failure path (the
                // previous shape leaked the access whenever the
                // start succeeded but the read returned nil).
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    do {
                        // Whole-bundle validation first; only a valid
                        // bundle touches presets, config or tweak domains.
                        let bundle = try PortableSettingsCodec.validate(data)
                        try StatusBarPresetStore.save(bundle.presets)
                        presets = bundle.presets
                        model.config = bundle.statusBar
                        try PortableSettingsCodec.applyTweakPreferences(bundle.tweakPreferences)
                        transferMessage = LilaCopy.localized("设置已导入。", "Settings imported.")
                    } catch { transferMessage = error.localizedDescription }
                } else {
                    transferMessage = LilaCopy.localized("导入失败：文件无法读取或访问权限已失效，请重新选择文件。",
                                                         "Import failed: the file could not be read or access expired. Pick the file again.")
                }
            }
        }
        .navigationTitle(L("Status Bar"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .fontWeight(.semibold)
                    .disabled(model.busy || !model.canApply)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            if model.offerRespring {
                Button(L("Refresh SpringBoard")) { model.alertMessage = nil; model.offerRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { model.alertMessage = nil; model.offerRespring = false }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}
