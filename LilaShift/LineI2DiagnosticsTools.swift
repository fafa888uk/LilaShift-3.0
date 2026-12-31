// SPDX-License-Identifier: GPL-3.0-only
// Line I2 diagnostics-zone tools: Advanced raw path tool (1-19),
// jailbreak environment check (T-23) and the paged diagnostic
// reader (T-25). All three are read-mostly, log every operation
// to the session log, and state their limits honestly.
import SwiftUI

// MARK: - 1-19 Advanced raw path tool

struct AdvancedPathToolView: View {
    let share: (TemporaryExport) -> Void
    @State private var path = ""
    @State private var heldPaths: [String] = []
    @State private var entries: [String] = []
    @State private var message: String?

    static let presetPaths = [
        "/private/var/mobile/Library",
        "/private/var/mobile/Media",
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/containers/Shared/SystemGroup",
    ]

    var body: some View {
        List {
            Section {
                Label(LilaCopy.localized("高风险：本页可对任意路径持有沙盒扩展。只有确切知道路径是什么时才继续。", "High risk: this page holds sandbox extensions for arbitrary paths. Only continue if you know exactly what the path is."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
            Section {
                TextField(LilaCopy.localized("路径", "Path"), text: $path).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker(LilaCopy.localized("预设路径", "Preset Paths"), selection: $path) {
                    Text(LilaCopy.localized("选择预设路径", "Choose a preset path")).tag("")
                    ForEach(Self.presetPaths, id: \.self) { Text($0).tag($0) }
                }
            } header: { Text(LilaCopy.localized("路径", "Path")) }
            Section {
                Button(LilaCopy.localized("持有扩展（签发并消费）", "Hold Extension (Issue & Consume)")) { hold() }
                    .disabled(path.isEmpty)
                Button(LilaCopy.localized("列出文件夹内容", "List Folder Contents")) { list() }
                    .disabled(path.isEmpty)
                Button(LilaCopy.localized("分享路径内容", "Share Path Contents")) { shareContents() }
                    .disabled(path.isEmpty)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            if !heldPaths.isEmpty {
                Section {
                    ForEach(heldPaths, id: \.self) { held in
                        HStack {
                            Text(held).font(.caption.monospaced())
                            Spacer()
                            Button(LilaCopy.localized("释放", "Release")) { release(held) }
                        }
                    }
                } header: { Text(LilaCopy.localized("已持有的扩展", "Held Extensions")) } footer: {
                    Text(LilaCopy.localized("已消费的沙盒扩展在本进程内持续有效；在此释放只是把路径从本页登记中移除，扩展本身在应用退出时失效。", "A consumed sandbox extension lives for the rest of this process; releasing here drops the path from this page's registry and the extension itself expires when the app exits."))
                }
            }
            if !entries.isEmpty {
                Section {
                    ForEach(entries, id: \.self) { Text($0).font(.caption.monospaced()) }
                } header: { Text(LilaCopy.localized("文件夹内容", "Folder Contents")) }
            }
        }
        .navigationTitle(LilaCopy.localized("高级路径工具", "Advanced Path Tool"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func log(_ text: String) {
        FacetLog.shared.append("[advanced-path] \(text)")
        message = text
    }

    private func hold() {
        do {
            try Hotd0g.grant(path)
            if !heldPaths.contains(path) { heldPaths.append(path) }
            log("held extension for \(path)")
        } catch { log("hold failed for \(path): \(error.localizedDescription)") }
    }

    private func release(_ held: String) {
        heldPaths.removeAll { $0 == held }
        log("released \(held) from the held registry (extension expires at process exit)")
    }

    private func list() {
        entries = Hotd0g.listDirectory(path)
        log("listed \(entries.count) entries under \(path)")
    }

    private func shareContents() {
        if let data = (try? Hotd0g.readOptional(path)) ?? nil {
            do {
                share(try TemporaryExport(data: data, name: (path as NSString).lastPathComponent))
                log("shared file contents of \(path)")
            } catch { log("share failed: \(error.localizedDescription)") }
        } else {
            let listing = Hotd0g.listDirectory(path).joined(separator: "\n")
            do {
                share(try TemporaryExport(data: Data(listing.utf8), name: "path-listing.txt"))
                log("shared folder listing of \(path)")
            } catch { log("share failed: \(error.localizedDescription)") }
        }
    }
}

// MARK: - T-23 Jailbreak environment check (read-only)

enum JailbreakDetector {
    static let suspiciousPaths = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib", "/usr/lib/substrate",
        "/etc/apt", "/var/lib/cydia", "/private/var/lib/apt",
        "/jb", "/var/jb", "/.installed_unc0ver", "/.bootstrapped_electra",
    ]
    static let suspiciousSchemes = ["cydia", "sileo", "zebra", "filza"]

    struct Result {
        var foundPaths: [String]
        var canOpenSchemes: [String]
        var isWritableSystemPath: Bool
        var verdict: String {
            if !foundPaths.isEmpty || !canOpenSchemes.isEmpty || isWritableSystemPath {
                return LilaCopy.localized("发现越狱痕迹。这是只读启发式检测，不构成确证。", "Jailbreak traces were found. This is a read-only heuristic check, not proof.")
            }
            return LilaCopy.localized("本次只读检测未发现越狱痕迹。没有痕迹不证明设备未越狱。", "No jailbreak traces found by this read-only check. Absence of traces is not proof the device is not jailbroken.")
        }
    }

    static func run() -> Result {
        let fm = FileManager.default
        let found = suspiciousPaths.filter { fm.fileExists(atPath: $0) }
        let schemes = suspiciousSchemes.filter {
            UIApplication.shared.canOpenURL(URL(string: "\($0)://")!)
        }
        let writable = fm.isWritableFile(atPath: "/private")
        return Result(foundPaths: found, canOpenSchemes: schemes, isWritableSystemPath: writable)
    }
}

struct JailbreakDetectionView: View {
    @State private var result: JailbreakDetector.Result?
    var body: some View {
        List {
            Section {
                Text(LilaCopy.localized("只读检查已知的越狱文件路径与 URL 协议。不写入、不改动任何内容。", "Read-only check of well-known jailbreak file paths and URL schemes. Nothing is written or changed."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let result {
                Section {
                    Text(result.verdict).font(.subheadline)
                    LabeledContent(LilaCopy.localized("发现的可疑路径", "Suspicious Paths Found"), value: "\(result.foundPaths.count)")
                    ForEach(result.foundPaths, id: \.self) { Text($0).font(.caption.monospaced()) }
                    LabeledContent(LilaCopy.localized("可打开的协议", "Openable Schemes"), value: result.canOpenSchemes.joined(separator: ", ").isEmpty ? L("None") : result.canOpenSchemes.joined(separator: ", "))
                    LabeledContent(LilaCopy.localized("系统路径可写", "System Path Writable"), value: result.isWritableSystemPath ? L("Yes") : L("No"))
                }
            }
            Section {
                Button(LilaCopy.localized("开始检测", "Run Check")) {
                    result = JailbreakDetector.run()
                    FacetLog.shared.append("[jailbreak-check] found=\(result?.foundPaths.count ?? 0)")
                }
            }
        }
        .navigationTitle(LilaCopy.localized("越狱环境检测", "Jailbreak Environment Check"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - T-25 Paged diagnostic reader

enum DiagnosticPager {
    static let pageSize = 6000
    static func pages(for text: String) -> [String] {
        guard !text.isEmpty else { return [""] }
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: pageSize, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
        }
        return result
    }
}

struct DiagnosticReaderView: View {
    let title: String
    let text: String
    let share: (TemporaryExport) -> Void
    @State private var pageIndex = 0
    private var pages: [String] { DiagnosticPager.pages(for: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(LilaCopy.localized("上一页", "Previous Page")) { pageIndex = max(0, pageIndex - 1) }
                    .disabled(pageIndex == 0)
                Spacer()
                Text(String(format: LilaCopy.localized("第 %lld 页，共 %lld 页", "Page %lld of %lld"), Int64(pageIndex + 1), Int64(pages.count)))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(LilaCopy.localized("下一页", "Next Page")) { pageIndex = min(pages.count - 1, pageIndex + 1) }
                    .disabled(pageIndex >= pages.count - 1)
            }
            ScrollView {
                Text(pages[min(pageIndex, pages.count - 1)])
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                // Full-text copy is localOnly: it never leaves the
                // device except through the explicit Share button.
                Button(LilaCopy.localized("复制全文", "Copy Full Text")) { UIPasteboard.localOnly.setString(text) }
                Spacer()
                Button(L("Share")) {
                    if let export = try? TemporaryExport(data: Data(text.utf8), name: "diagnostic.txt") {
                        share(export)
                    }
                }
            }
        }
        .padding()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// UIPasteboard helper: a pasteboard whose items expire and are
/// marked localOnly so copied diagnostics are not synced.
private extension UIPasteboard {
    static var localOnly: UIPasteboard {
        UIPasteboard(name: .init(rawValue: "lila.diagnostics.localOnly"), create: true) ?? .general
    }
    func setString(_ string: String) {
        setItems([["public.utf8-plain-text": string]],
                 options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
    }
}
