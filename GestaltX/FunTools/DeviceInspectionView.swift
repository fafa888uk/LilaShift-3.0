// SPDX-License-Identifier: GPL-3.0-only
// Device inspection report (roadmap batch 2 item 14): one page
// that assembles what the app can actually read about this
// device — model, system, sales region, storage, battery and
// the changes LilaShift itself has recorded — into a single
// report that can be shared as text or as an image. Every row
// comes from an existing reader (LilaDeviceIdentity,
// DeviceDiagnosticsReader, BatteryPowerReader, the live
// Gestalt probe, ChangeRecordStore); a value a reader cannot
// produce is shown as unavailable, never guessed. The change
// list is LilaShift's own recorded history only — this page
// does not claim to detect changes made by other tools.
import Foundation
import SwiftUI
import UIKit

private func diText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

struct DeviceInspectionData: Equatable, Sendable {
    var modelName: String
    var modelIdentifier: String?
    var systemVersion: String
    var systemBuild: String
    var regionCode: String?
    var screenText: String?
    var storageText: String?
    var memoryText: String?
    var batteryHealthText: String?
    var batteryCycleText: String?
    var batteryCapacityText: String?
    var changedFeatures: [String]
    var changeRecordCount: Int
    var generatedAt: Date

    var plainText: String {
        var lines: [String] = [diText("紫序验机报告", "LilaShift Device Inspection Report")]
        lines.append("\(diText("机型", "Model")): \(modelName)")
        if let modelIdentifier { lines.append("\(diText("标识", "Identifier")): \(modelIdentifier)") }
        lines.append("\(diText("系统", "System")): \(systemVersion) (\(systemBuild))")
        lines.append("\(diText("销售地区", "Sales region")): \(regionCode ?? diText("读不到", "Unavailable"))")
        if let screenText { lines.append("\(diText("屏幕", "Screen")): \(screenText)") }
        if let storageText { lines.append("\(diText("存储", "Storage")): \(storageText)") }
        if let memoryText { lines.append("\(diText("内存", "Memory")): \(memoryText)") }
        if let batteryHealthText { lines.append("\(diText("电池健康", "Battery health")): \(batteryHealthText)") }
        if let batteryCycleText { lines.append("\(diText("循环次数", "Cycle count")): \(batteryCycleText)") }
        if let batteryCapacityText { lines.append("\(diText("电池容量", "Battery capacity")): \(batteryCapacityText)") }
        if changedFeatures.isEmpty {
            lines.append(diText("紫序改动记录：无", "Changes recorded by LilaShift: none"))
        } else {
            lines.append(diText("紫序改动记录（\(changeRecordCount) 条）：",
                                "Changes recorded by LilaShift (\(changeRecordCount)):"))
            for feature in changedFeatures { lines.append("• \(feature)") }
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        lines.append("\(diText("生成时间", "Generated")): \(formatter.string(from: generatedAt))")
        return lines.joined(separator: "\n")
    }
}

enum DeviceInspectionAssembler {
    @MainActor
    static func assemble() async -> DeviceInspectionData {
        let identity = LilaDeviceIdentity.current
        let diagnostics = await DeviceDiagnosticsReader.read(screen: nil)
        let battery = await DeviceDiagnosticsReader.measure { BatteryPowerReader.read() } ?? BatteryPowerReading()
        let region = await DeviceDiagnosticsReader.measure {
            LiveGestaltProbe.queryString(GestaltKeys.regionCode)
        } ?? nil

        var storageText: String?
        if let total = diagnostics.diskCapacity.totalBytes {
            let totalText = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            if let free = diagnostics.diskCapacity.availableBytes ?? diagnostics.diskCapacity.opportunisticBytes {
                let freeText = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
                storageText = diText("共 \(totalText)，可用 \(freeText)", "\(totalText) total, \(freeText) available")
            } else {
                storageText = totalText
            }
        }
        var memoryText: String?
        if let memory = diagnostics.physicalMemoryBytes {
            memoryText = ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory)
        }
        var screenText: String?
        if let identifier = identity.modelIdentifier,
           let spec = DeviceKitModelTable.spec(forIdentifier: identifier) {
            screenText = String(format: "%.1f\" · %d×%d · %d ppi",
                                spec.diagonalInches, spec.pixelWidth, spec.pixelHeight, spec.pixelsPerInch)
        }
        var healthText: String?
        if let health = battery.trueHealthPercent {
            healthText = String(format: "%.0f%%", health)
        }
        var capacityText: String?
        if let full = battery.fullChargeCapacityMilliampHours,
           let design = battery.designCapacityMilliampHours {
            capacityText = "\(full) / \(design) mAh"
        }

        var changedFeatures: [String] = []
        var recordCount = 0
        if let deviceID = RestoreIntelligence.installationDeviceID {
            let records = (try? ChangeRecordStore(
                directory: RestoreIntelligence.historyDirectory,
                deviceID: deviceID).load()) ?? []
            recordCount = records.count
            changedFeatures = Array(Set(records.map(\.featureID))).sorted()
        }

        return DeviceInspectionData(
            modelName: identity.marketingName,
            modelIdentifier: identity.modelIdentifier,
            systemVersion: identity.systemVersion,
            systemBuild: identity.systemBuild,
            regionCode: region,
            screenText: screenText,
            storageText: storageText,
            memoryText: memoryText,
            batteryHealthText: healthText,
            batteryCycleText: battery.cycleCount.map(String.init),
            batteryCapacityText: capacityText,
            changedFeatures: changedFeatures,
            changeRecordCount: recordCount,
            generatedAt: Date())
    }
}

private struct InspectionReportCard: View {
    let data: DeviceInspectionData

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(diText("紫序验机报告", "LilaShift Device Inspection Report"))
                .font(.headline)
            Text(data.plainText)
                .font(.system(.footnote, design: .monospaced))
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }
}

struct FunDeviceInspectionView: View {
    @State private var data: DeviceInspectionData?
    @State private var loading = false

    var body: some View {
        List {
            Section {
                Text(diText("把这台机器紫序能读到的关键信息汇成一份报告：机型、系统、销售地区、存储、电池与紫序自己的改动记录，可分享成文字或图片。读不到的值如实显示读不到，不猜。改动清单只含紫序自己记录过的改动，不声称能检测其他工具的改动。",
                            "Assembles the key facts LilaShift can read about this device — model, system, sales region, storage, battery and LilaShift's own recorded changes — into one report, shareable as text or image. Values that cannot be read are shown as unavailable, never guessed. The change list covers only changes LilaShift itself recorded; it does not claim to detect other tools' changes."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if loading {
                Section { ProgressView() }
            }
            if let data {
                Section(diText("设备", "Device")) {
                    LabeledContent(diText("机型", "Model"), value: data.modelName)
                    if let identifier = data.modelIdentifier {
                        LabeledContent(diText("标识", "Identifier"), value: identifier)
                    }
                    LabeledContent(diText("系统", "System"), value: "\(data.systemVersion) (\(data.systemBuild))")
                    LabeledContent(diText("销售地区", "Sales region"),
                                   value: data.regionCode ?? diText("读不到", "Unavailable"))
                    if let screenText = data.screenText {
                        LabeledContent(diText("屏幕", "Screen"), value: screenText)
                    }
                    if let storageText = data.storageText {
                        LabeledContent(diText("存储", "Storage"), value: storageText)
                    }
                    if let memoryText = data.memoryText {
                        LabeledContent(diText("内存", "Memory"), value: memoryText)
                    }
                }
                Section(diText("电池", "Battery")) {
                    LabeledContent(diText("健康度", "Health"),
                                   value: data.batteryHealthText ?? diText("读不到", "Unavailable"))
                    LabeledContent(diText("循环次数", "Cycle count"),
                                   value: data.batteryCycleText ?? diText("读不到", "Unavailable"))
                    if let capacityText = data.batteryCapacityText {
                        LabeledContent(diText("实际 / 设计容量", "Actual / design capacity"), value: capacityText)
                    }
                }
                Section(diText("紫序改动记录", "Changes recorded by LilaShift")) {
                    if data.changedFeatures.isEmpty {
                        Text(diText("暂无紫序记录过的改动。", "No changes recorded by LilaShift yet."))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(data.changedFeatures, id: \.self) { feature in
                            Text(feature)
                        }
                    }
                }
                Section(diText("分享报告", "Share report")) {
                    ShareLink(item: data.plainText) {
                        Label(diText("分享文字版", "Share as text"), systemImage: "doc.text")
                    }
                    ShareLink(item: renderImage(data),
                              preview: SharePreview(diText("紫序验机报告", "LilaShift Device Inspection Report"))) {
                        Label(diText("分享图片版", "Share as image"), systemImage: "photo")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(diText("验机报告", "Device Inspection Report"))
        .task {
            loading = true
            data = await DeviceInspectionAssembler.assemble()
            loading = false
        }
    }

    @MainActor
    private func renderImage(_ data: DeviceInspectionData) -> Image {
        let renderer = ImageRenderer(content: InspectionReportCard(data: data))
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            return Image(uiImage: uiImage)
        }
        return Image(systemName: "doc.text.magnifyingglass")
    }
}
