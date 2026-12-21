// SPDX-License-Identifier: GPL-3.0-only
// Plugin injection manager page + the plugin selection block
// embedded in the signing page. The manager owns the library
// (import / enable / disable / weak-link / delete, dependency
// readout); the signing page only picks which enabled plugins
// go into the next manual install.
import SwiftUI
import UniformTypeIdentifiers

private func piText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

private struct PluginFilePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let complete: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(complete: complete, cancel: { dismiss() })
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // public.item + folder: dylib/deb are files, while
        // framework/bundle/appex may present as folders. The
        // store validates extension and content either way.
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item, .folder], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController,
                                context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: ([URL]) -> Void
        let cancel: () -> Void
        init(complete: @escaping ([URL]) -> Void, cancel: @escaping () -> Void) {
            self.complete = complete
            self.cancel = cancel
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            cancel()
        }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            complete(urls)
            cancel()
        }
    }
}

struct PluginInjectView: View {
    private let store = PluginLibraryStore.shared
    @State private var records: [PluginRecord] = []
    @State private var catalogUnreadable = false
    @State private var picking = false
    @State private var busy = false
    @State private var status = ""
    @State private var statusFailed = false
    @State private var confirmRemove: PluginRecord?

    private var enabledRecords: [PluginRecord] {
        records.filter(\.enabled)
    }
    /// Missing strong dependencies across the enabled set
    /// (host Frameworks unknown here, so this is the
    /// library-level warning; signing re-checks against the
    /// actual IPA).
    private var missingDependencies: [PluginDependency] {
        PluginDependencyCheck.missing(plugins: enabledRecords,
                                      hostProvidedNames: [])
    }

    var body: some View {
        List {
            Section {
                Text(piText(
                    "把 dylib、deb、framework、bundle、appex 插件注入到其他应用：导入到插件库后，在「应用签名」导入 IPA 时勾选要注入的插件，签名时自动写入应用并一起重签。deb 会自动解包其中的插件；appex 包名会改到宿主应用名下，需要描述文件覆盖该扩展包名。",
                    "Inject dylib, deb, framework, bundle and appex plugins into other apps: import them into the library, then tick the ones to inject when signing an IPA under App Signing; they are written into the app and re-signed with it. Deb packages are unpacked automatically; an appex identifier is rewritten under the host app and needs a profile covering it."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    picking = true
                } label: {
                    Label(piText("导入插件", "Import plugins"),
                          systemImage: "square.and.arrow.down")
                }
                .disabled(busy)
                .accessibilityIdentifier("plugin-inject-import")
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(piText("正在导入并检查依赖…",
                                    "Importing and checking dependencies…"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(statusFailed ? Color.red : Color.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("plugin-inject-status")
                }
                if catalogUnreadable {
                    Label(piText("插件库目录文件无法读取，下方列表不代表没有插件；请勿据此判断。",
                                 "The plugin catalog cannot be read; the list below does not prove the library is empty."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            if !missingDependencies.isEmpty {
                Section {
                    ForEach(missingDependencies, id: \.installName) { dependency in
                        Label(
                            piText("已启用插件缺少依赖：\(PluginDependencyCheck.label(for: dependency))。导入并启用提供它的插件（如 ElleKit），否则签名时会被拦下，或开启弱链接降级（应用能打开、插件多半不生效）。",
                                   "Enabled plugins are missing \(PluginDependencyCheck.label(for: dependency)). Import and enable a plugin that provides it (such as ElleKit), or signing will be blocked unless the weak-link downgrade is on (app launches, plugin most likely inert)."),
                            systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                            .accessibilityIdentifier("plugin-inject-missing")
                    }
                } header: {
                    Text(piText("依赖检查", "Dependency check"))
                }
            }
            Section {
                if records.isEmpty {
                    Text(piText("插件库是空的。点上方「导入插件」添加 dylib / deb / framework / bundle / appex（也支持装着单个插件的 zip）。",
                                "The library is empty. Tap Import plugins to add a dylib / deb / framework / bundle / appex (a zip holding plugins also works)."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("plugin-inject-empty")
                }
                ForEach(records) { record in
                    pluginRow(record)
                }
            } header: {
                Text(piText("插件库（\(records.count)）",
                            "Plugin library (\(records.count))"))
            } footer: {
                Text(piText("停用的插件不会出现在签名页的注入选项里。弱链接注入指用 LC_LOAD_WEAK_DYLIB 加载：插件加载失败时宿主应用仍能打开，适合不确定兼容性的插件。主程序 Mach-O 表头没有空隙的 IPA 无法注入，签名时会明确报错、不会产出损坏的包。",
                            "Disabled plugins do not appear in the signing page's injection options. Weak-link injection loads via LC_LOAD_WEAK_DYLIB so the host still launches if the plugin fails to load. An IPA whose main executable has no Mach-O header slack cannot be injected; signing fails with a clear message instead of producing a corrupt package."))
            }
        }
        .lilaPageBackground()
        .tint(LilaColors.brand)
        .navigationTitle(piText("插件注入", "Plugin Injection"))
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .sheet(isPresented: $picking) {
            PluginFilePicker { urls in
                Task { await importURLs(urls) }
            }
        }
        .confirmationDialog(
            confirmRemove.map {
                piText("从插件库删除「\($0.name)」？已安装应用里的副本不受影响；之后续签若仍按原配置注入会明确报错，需重新导入。",
                       "Remove “\($0.name)” from the library? Copies already installed are unaffected; a later renewal that still injects it will fail clearly until it is re-imported.")
            } ?? "",
            isPresented: Binding(get: { confirmRemove != nil },
                                 set: { if !$0 { confirmRemove = nil } }),
            titleVisibility: .visible) {
            Button(piText("删除插件", "Remove plugin"), role: .destructive) {
                if let record = confirmRemove {
                    confirmRemove = nil
                    perform { try store.remove(record.id) }
                }
            }
            Button(piText("取消", "Cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func pluginRow(_ record: PluginRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: record.kind.symbol)
                    .foregroundStyle(LilaColors.brand)
                VStack(alignment: .leading, spacing: 1) {
                    Text(record.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(piText(record.kind.titleZH, record.kind.titleEN)
                         + " · " + ByteCountFormatter.string(
                             fromByteCount: record.sizeBytes,
                             countStyle: .file)
                         + (record.bundleID.map { " · " + $0 } ?? ""))
                        .font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { record.enabled },
                    set: { enabled in
                        perform { try store.setEnabled(record.id, enabled: enabled) }
                    }))
                    .labelsHidden()
                    .accessibilityIdentifier("plugin-inject-enabled-\(record.name)")
            }
            if !record.containedNames.isEmpty, record.kind == .deb {
                Text(piText("包含：", "Contains: ")
                     + record.containedNames.joined(separator: "、"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            let strong = record.dependencies.filter { !$0.weak }
            if !strong.isEmpty {
                Text(piText("依赖：", "Depends on: ")
                     + strong.map { PluginDependencyCheck.label(for: $0) }
                        .joined(separator: "、"))
                    .font(.footnote)
                    .foregroundStyle(
                        strong.contains {
                            PluginDependencyCheck.isKnownRuntime($0)
                        } ? Color.orange : Color.secondary)
            }
            HStack(spacing: 16) {
                if record.kind == .dylib || record.kind == .framework
                    || record.kind == .deb {
                    Toggle(piText("弱链接注入", "Weak-link"),
                           isOn: Binding(
                               get: { record.weakLink },
                               set: { weak in
                                   perform {
                                       try store.setWeakLink(record.id,
                                                             weakLink: weak)
                                   }
                               }))
                        .font(.footnote)
                        .accessibilityIdentifier("plugin-inject-weak-\(record.name)")
                }
                Spacer()
                Button(piText("删除", "Remove"), role: .destructive) {
                    confirmRemove = record
                }
                .font(.footnote)
                .accessibilityIdentifier("plugin-inject-remove-\(record.name)")
            }
        }
        .padding(.vertical, 2)
    }

    private func reload() {
        records = store.load()
        catalogUnreadable = store.catalogUnreadable
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            status = ""
            statusFailed = false
        } catch {
            status = error.localizedDescription
            statusFailed = true
        }
        reload()
    }

    private func importURLs(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        busy = true
        defer { busy = false }
        var imported: [String] = []
        var failures: [String] = []
        for url in urls {
            do {
                let added = try await Task.detached(priority: .userInitiated) {
                    try PluginLibraryStore.shared.importPlugins(from: url)
                }.value
                imported.append(contentsOf: added.map(\.name))
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if failures.isEmpty {
            status = piText("已导入：\(imported.joined(separator: "、"))",
                            "Imported: \(imported.joined(separator: ", "))")
            statusFailed = false
        } else {
            status = (imported.isEmpty ? "" : piText(
                "已导入：\(imported.joined(separator: "、"))。\n",
                "Imported: \(imported.joined(separator: ", ")).\n"))
                + failures.joined(separator: "\n")
            statusFailed = true
        }
        reload()
    }
}

/// Plugin selection embedded in the signing page's other-apps
/// section: enabled library plugins with per-install ticks
/// (default: all enabled), plus the missing-dependency
/// weak-link downgrade switch. Selection state lives in the
/// signing view and is passed to the install call.
struct PluginSelectionSection: View {
    /// Ordered selection: injection order follows library
    /// order, so a runtime imported before its tweaks loads
    /// first.
    @Binding var selectedIDs: [UUID]
    @Binding var weakDowngrade: Bool
    @State private var records: [PluginRecord] = []
    @State private var loaded = false

    private var enabledRecords: [PluginRecord] {
        records.filter(\.enabled)
    }
    private var selectedRecords: [PluginRecord] {
        selectedIDs.compactMap { id in
            enabledRecords.first { $0.id == id }
        }
    }
    private var missingDependencies: [PluginDependency] {
        PluginDependencyCheck.missing(plugins: selectedRecords,
                                      hostProvidedNames: [])
    }

    var body: some View {
        Group {
            if enabledRecords.isEmpty {
                Text(piText("插件注入：插件库暂无已启用插件。在主页「签名与安装 → 插件注入」导入 dylib / deb 等插件后，可在这里勾选注入到本次签名。",
                            "Plugin injection: no enabled plugins in the library. Import dylib / deb plugins under Home → Signing & Install → Plugin Injection, then tick them here to inject into this signing."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("signing-plugin-empty")
            } else {
                ForEach(enabledRecords) { record in
                    Toggle(isOn: Binding(
                        get: { selectedIDs.contains(record.id) },
                        set: { on in
                            if on {
                                // Keep library order regardless of
                                // tick order.
                                let enabled = enabledRecords.map(\.id)
                                selectedIDs = enabled.filter {
                                    $0 == record.id
                                        || selectedIDs.contains($0)
                                }
                            } else {
                                selectedIDs.removeAll { $0 == record.id }
                            }
                        })) {
                        Label(piText("注入 \(record.name)",
                                     "Inject \(record.name)"),
                              systemImage: record.kind.symbol)
                            .font(.subheadline)
                    }
                    .accessibilityIdentifier("signing-plugin-\(record.name)")
                }
                if !selectedRecords.isEmpty {
                    Toggle(piText("缺依赖时弱链接降级（应用能打开，插件多半不生效）",
                                  "Weak-link downgrade when a dependency is missing (app launches, plugin most likely inert)"),
                           isOn: $weakDowngrade)
                        .font(.footnote)
                        .accessibilityIdentifier("signing-plugin-weak-downgrade")
                    if !missingDependencies.isEmpty {
                        Text(piText(
                            "所选插件缺少依赖：\(missingDependencies.map { PluginDependencyCheck.label(for: $0) }.joined(separator: "、"))。"
                                + (weakDowngrade
                                   ? "已开启弱链接降级：签名会继续，但插件多半不生效。"
                                   : "签名会被拦下；请导入提供依赖的插件并勾选，或开启上方弱链接降级。"),
                            "Selected plugins are missing: \(missingDependencies.map { PluginDependencyCheck.label(for: $0) }.joined(separator: ", ")). "
                                + (weakDowngrade
                                   ? "Weak-link downgrade is on: signing continues, but the plugin will most likely do nothing."
                                   : "Signing will be blocked; import and tick a plugin that provides them, or turn on the weak-link downgrade above.")))
                            .font(.footnote).foregroundStyle(.orange)
                            .accessibilityIdentifier("signing-plugin-missing")
                    }
                }
            }
        }
        .task {
            records = PluginLibraryStore.shared.load()
            if !loaded {
                // Default: every enabled plugin is ticked for
                // this install; the user unticks per install.
                selectedIDs = enabledRecords.map(\.id)
                loaded = true
            } else {
                let enabled = Set(enabledRecords.map(\.id))
                selectedIDs = selectedIDs.filter { enabled.contains($0) }
            }
        }
    }
}
