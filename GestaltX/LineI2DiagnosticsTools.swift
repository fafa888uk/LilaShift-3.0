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
                Label(L("High risk: this page holds sandbox extensions for arbitrary paths. Only continue if you know exactly what the path is."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
            Section {
                TextField(L("Path"), text: $path).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker(L("Preset Paths"), selection: $path) {
                    Text(L("Choose a preset path")).tag("")
                    ForEach(Self.presetPaths, id: \.self) { Text($0).tag($0) }
                }
            } header: { Text(L("Path")) }
            Section {
                Button(L("Hold Extension (Issue & Consume)")) { hold() }
                    .disabled(path.isEmpty)
                Button(L("List Folder Contents")) { list() }
                    .disabled(path.isEmpty)
                Button(L("Share Path Contents")) { shareContents() }
                    .disabled(path.isEmpty)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            if !heldPaths.isEmpty {
                Section {
                    ForEach(heldPaths, id: \.self) { held in
                        HStack {
                            Text(held).font(.caption.monospaced())
                            Spacer()
                            Button(L("Release")) { release(held) }
                        }
                    }
                } header: { Text(L("Held Extensions")) } footer: {
                    Text(L("A consumed sandbox extension lives for the rest of this process; releasing here drops the path from this page's registry and the extension itself expires when the app exits."))
                }
            }
            if !entries.isEmpty {
                Section {
                    ForEach(entries, id: \.self) { Text($0).font(.caption.monospaced()) }
                } header: { Text(L("Folder Contents")) }
            }
        }
        .navigationTitle(L("Advanced Path Tool"))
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
        if let data = try? Hotd0g.readOptional(path), let data {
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
                return L("Jailbreak traces were found. This is a read-only heuristic check, not proof.")
            }
            return L("No jailbreak traces found by this read-only check. Absence of traces is not proof the device is not jailbroken.")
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
                Text(L("Read-only check of well-known jailbreak file paths and URL schemes. Nothing is written or changed."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let result {
                Section {
                    Text(result.verdict).font(.subheadline)
                    LabeledContent(L("Suspicious Paths Found"), value: "\(result.foundPaths.count)")
                    ForEach(result.foundPaths, id: \.self) { Text($0).font(.caption.monospaced()) }
                    LabeledContent(L("Openable Schemes"), value: result.canOpenSchemes.joined(separator: ", ").isEmpty ? L("None") : result.canOpenSchemes.joined(separator: ", "))
                    LabeledContent(L("System Path Writable"), value: result.isWritableSystemPath ? L("Yes") : L("No"))
                }
            }
            Section {
                Button(L("Run Check")) {
                    result = JailbreakDetector.run()
                    FacetLog.shared.append("[jailbreak-check] found=\(result?.foundPaths.count ?? 0)")
                }
            }
        }
        .navigationTitle(L("Jailbreak Environment Check"))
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
                Button(L("Previous Page")) { pageIndex = max(0, pageIndex - 1) }
                    .disabled(pageIndex == 0)
                Spacer()
                Text(String(format: L("Page %lld of %lld"), Int64(pageIndex + 1), Int64(pages.count)))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Next Page")) { pageIndex = min(pages.count - 1, pageIndex + 1) }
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
                Button(L("Copy Full Text")) { UIPasteboard.localOnly.setString(text) }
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
