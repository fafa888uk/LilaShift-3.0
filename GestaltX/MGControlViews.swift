// SPDX-License-Identifier: GPL-3.0-only
// MG Control (FieldsView + FieldEditorView), split out of ContentView.swift in Stage 3.
import SwiftUI

struct FieldsView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var search = ""
    @State private var draft: FieldDraft?
    @State private var topDraft: FieldDraft?
    @State private var deletesKey: String?
    @State private var deletesTopKey: String?
    /// Debounced search text: the key list filters on the published
    /// value, so fast typing rebuilds the filtered list once per
    /// pause instead of once per keystroke.
    @StateObject private var searchDebouncer = SearchDebouncer()
    /// Keys matching the search, from one preview snapshot. Takes
    /// the snapshot as a parameter so the body can build the preview
    /// once per evaluation and share it between the list and every
    /// row, instead of rebuilding the complete document per row.
    private func keys(in extra: [String: Any]) -> [String] {
        // Preview applies staged presets. Reuse one snapshot while filtering so each value
        // lookup does not rebuild the complete document on the main actor.
        let query = searchDebouncer.debounced
        return extra.keys.sorted().filter { key in
            query.isEmpty || key.localizedCaseInsensitiveContains(query) || valueText(key, in: extra).localizedCaseInsensitiveContains(query)
        }
    }
    private func valueText(_ key: String, in extra: [String: Any] = [:]) -> String {
        // Uses only the passed snapshot: the old fallback rebuilt
        // the preview here when the snapshot was empty, which put
        // a document build back into every row.
        guard let value = extra[key] else { return "" }
        let type = PlistValueKind.detect(value)
        if type == .data { return String(format: L("%lld bytes"), Int64((value as? Data)?.count ?? 0)) }
        return type.text(for: value)
    }
    var body: some View {
        // One preview build per body evaluation: the key list, the
        // row buttons and the row value texts all read this one
        // snapshot instead of rebuilding the document per row.
        let extra = model.preview?.extra ?? [:]
        let visibleKeys = keys(in: extra)
        return List {
            accessDetails
            if !model.hasDocument {
                ContentUnavailableView(L("No Document Open"), systemImage: "doc.text.magnifyingglass", description: Text(L("Read MobileGestalt in Tools, or share this device's plist to LilaShift.")))
            } else {
                if let snapshot = model.snapshot {
                    PlistReadSummary(snapshot: snapshot)
                        .id(snapshot.openedAt)
                }
                Section {
                    ForEach(visibleKeys, id: \.self) { key in
                        Button {
                            guard let value = extra[key] else { return }
                            let kind = PlistValueKind.detect(value)
                            draft = FieldDraft(originalKey: key, key: key, kind: kind, text: kind.text(for: value), originalValue: value)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(key).font(.system(.subheadline, design: .monospaced)).foregroundStyle(.primary).lineLimit(2)
                                    Spacer(minLength: 4)
                                    if let value = extra[key] {
                                        Text(L(PlistValueKind.detect(value).rawValue)).font(.caption2).foregroundStyle(Color.gestaltAccent)
                                    }
                                }
                                Text(valueText(key, in: extra)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }.padding(.vertical, 5)
                        }
                        .swipeActions(allowsFullSwipe: false) { Button(L("Delete")) { deletesKey = key }.tint(.red) }
                    }
                } header: { Text("CacheExtra") }
                // Checklist 234: the top level (every key except
                // CacheExtra itself) is searchable and editable
                // here too — but never deletable, and its keys
                // cannot be renamed.
                let topLevel = model.preview?.topLevelKeys ?? []
                let visibleTop = topLevel.filter { key in
                    let query = searchDebouncer.debounced
                    guard !query.isEmpty else { return true }
                    if key.localizedCaseInsensitiveContains(query) { return true }
                    guard let value = model.preview?.topLevelValue(for: key) else { return false }
                    let kind = PlistValueKind.detect(value)
                    return kind.text(for: value).localizedCaseInsensitiveContains(query)
                }
                if !visibleTop.isEmpty {
                    Section {
                        ForEach(visibleTop, id: \.self) { key in
                            Button {
                                guard let value = model.preview?.topLevelValue(for: key) else { return }
                                let kind = PlistValueKind.detect(value)
                                topDraft = FieldDraft(originalKey: key, key: key, kind: kind, text: kind.text(for: value), originalValue: value)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(key).font(.system(.subheadline, design: .monospaced)).foregroundStyle(.primary).lineLimit(2)
                                        Spacer(minLength: 4)
                                        if let value = model.preview?.topLevelValue(for: key) {
                                            Text(L(PlistValueKind.detect(value).rawValue)).font(.caption2).foregroundStyle(Color.gestaltAccent)
                                        }
                                    }
                                    if let value = model.preview?.topLevelValue(for: key) {
                                        Text(PlistValueKind.detect(value) == .data
                                             ? String(format: L("%lld bytes"), Int64((value as? Data)?.count ?? 0))
                                             : PlistValueKind.detect(value).text(for: value))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }.padding(.vertical, 5)
                            }
                            .swipeActions(allowsFullSwipe: false) { Button(L("Delete")) { deletesTopKey = key }.tint(.red) }
                        }
                    } header: { Text(L("Top Level")) }
                }
                if visibleKeys.isEmpty { ContentUnavailableView.search(text: search) }
            }
        }
        .task { await model.refreshMobileGestaltAuthorization() }
        .navigationTitle(L("MG Control"))
        .searchable(text: $search, prompt: L("Search keys and values"))
        .onChange(of: search) { _, newValue in searchDebouncer.submit(newValue) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { draft = FieldDraft() } label: { Image(systemName: "plus").accessibilityLabel(L("Add Field")) }
                    .disabled(!model.hasDocument || model.isBusy)
            }
        }
        .sheet(item: $draft) { FieldEditorView(draft: $0).environmentObject(model) }.disabled(model.isBusy)
        .sheet(item: $topDraft) { TopLevelFieldEditorView(draft: $0).environmentObject(model) }.disabled(model.isBusy)
        .alert(L("Delete this field?"), isPresented: Binding(get: { deletesKey != nil }, set: { if !$0 { deletesKey = nil } })) {
            Button(L("Cancel"), role: .cancel) { deletesKey = nil }
            Button(L("Delete"), role: .destructive) { if let key = deletesKey { model.removeField(key) }; deletesKey = nil }
        } message: { Text(L("The deletion is staged. The device file changes only after you apply.")) }
        .alert(LilaCopy.localized("删除这个顶层键？", "Delete this top-level key?"), isPresented: Binding(get: { deletesTopKey != nil }, set: { if !$0 { deletesTopKey = nil } })) {
            Button(L("Cancel"), role: .cancel) { deletesTopKey = nil }
            Button(L("Delete"), role: .destructive) { if let key = deletesTopKey { model.removeTopLevelField(key) }; deletesTopKey = nil }
        } message: { Text(L("The deletion is staged. The device file changes only after you apply.")) }
    }

    private var accessDetails: some View {
        let access = model.mobileGestaltAccess
        // Lease-aware merged verdict, same computation ContentView
        // uses: the direct-container inspection alone reports
        // "Unavailable" on iOS 27.3 even when the GX lease route
        // read the cache fine, so the status follows
        // `liveReadBlocked` (blocked only when neither route can
        // read) once an access check has actually run.
        let readStatus = model.isReading ? "Cache Read In Progress" :
            access.authorization == .unchecked && model.liveAccessVerdict == nil ? "Authority Not Checked" :
            !model.liveReadBlocked && model.lastLiveReadError == nil ? "Available" : "Unavailable"
        let source = switch model.snapshot?.source {
        case .device: AL("Live System Cache")
        case .local: AL("Local Plist")
        case nil: model.publicProfile == nil ? L("No Document Open") : AL("Public Device Information")
        }
        return Section {
            DisclosureGroup {
                LabeledContent(AL("System Cache Write Access"),
                               value: AL(access.authorization == .unchecked ? "Authority Not Checked" :
                                         access.canWrite ? "Authorized" : "Not Authorized"))
                LabeledContent(AL("Plist File Import"), value: AL(model.isBusy ? "Temporarily Busy" : "Available"))
                LabeledContent(AL("Data Source"), value: source)
                LabeledContent(AL("Last Successful Cache Read")) {
                    if let time = model.lastLiveReadAt {
                        Text(time.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text(AL("No Successful Cache Read"))
                    }
                }
                Text(AL(access.authorization.detailKey)).font(.footnote).foregroundStyle(.secondary)
                if let error = model.lastLiveReadError ??
                    (model.liveReadBlocked ? access.unavailableKey.map(AL) : nil) {
                    LabeledContent(AL("Last Cache Read Error"), value: error)
                }
            } label: {
                LabeledContent(AL("Live System Cache Read"), value: AL(readStatus))
            }
            if model.snapshot?.source == .local {
                Text(AL("Edits stay in the local plist. Export it to keep a copy."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if model.hasDocument && !model.liveReadBlocked {
                Button(L("Read MobileGestalt")) { Task { await model.connect() } }
                    .disabled(model.isBusy || model.changeCount != 0)
            }
        }
        .accessibilityIdentifier("mg-access-details")
    }
}

private struct PlistReadSummary: View {
    let snapshot: DocumentSnapshot
    @State private var digest: String?

    var body: some View {
        DisclosureGroup(AL("Plist Read Details")) {
            LabeledContent(AL("Data Source"), value: AL(snapshot.source == .device ? "Live System Cache" : "Local Plist"))
            LabeledContent(AL("Snapshot Time")) {
                Text(snapshot.openedAt.formatted(date: .abbreviated, time: .standard))
            }
            LabeledContent("CacheExtra", value: snapshot.document.extra.count.formatted())
            LabeledContent("CacheData", value: snapshot.document.cacheData.map {
                String(format: L("%lld bytes"), Int64($0.count))
            } ?? fieldStatus("CacheData"))
            LabeledContent("CacheUUID", value: snapshot.document.cacheUUID ?? fieldStatus("CacheUUID"))
            LabeledContent("CacheVersion", value: snapshot.document.root["CacheVersion"].flatMap {
                ($0 as? String) ?? ($0 as? NSNumber)?.stringValue
            } ?? fieldStatus("CacheVersion"))
            if let digest {
                LabeledContent(L("SHA-256")) {
                    Text(digest).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .task {
            let value = await Task.detached(priority: .utility) { [snapshot] in snapshot.sha256 }.value
            if !Task.isCancelled { digest = value }
        }
    }

    private func fieldStatus(_ key: String) -> String {
        AL(snapshot.document.root[key] == nil ? "Field Missing" : "Unexpected Field Type")
    }
}

/// Editor for a top-level key (checklist 234): same value editing
/// as FieldEditorView, but the key name is fixed and staging goes
/// through `stageTopLevel`.
struct TopLevelFieldEditorView: View {
    @State var draft: FieldDraft
    @State private var error: String?
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section(L("Key")) {
                    // Line I2: top-level keys may be renamed here; the
                    // rename is staged and guarded like any other edit.
                    TextField(L("Field Key"), text: $draft.key).font(.system(.subheadline, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(LilaCopy.localized("顶层键改名只是暂存。应用后才改动设备文件。", "Renaming a top-level key is staged. The device file changes only after you apply.")).font(.footnote).foregroundStyle(.secondary)
                }
                Section(L("Value")) {
                    Picker(L("Type"), selection: $draft.kind) { ForEach(PlistValueKind.allCases) { Text(L($0.rawValue)).tag($0) } }
                    TextEditor(text: $draft.text).font(.system(.subheadline, design: .monospaced))
                        .frame(minHeight: 150).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if draft.kind == .data {
                    Section { Text(LilaCopy.localized("数据值使用 Base64 编码，或使用 json: 前缀加 JSON 文本。", "Data values use Base64 encoding, or a json: prefix followed by JSON text.")).font(.footnote).foregroundStyle(.secondary) }
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle(L("Edit Field"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Stage")) {
                        do { try model.stageTopLevel(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}

struct FieldEditorView: View {
    @State var draft: FieldDraft
    @State private var error: String?
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section(L("Key")) {
                    TextField(L("Field Key"), text: $draft.key).font(.system(.subheadline, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section(L("Value")) {
                    Picker(L("Type"), selection: $draft.kind) { ForEach(PlistValueKind.allCases) { Text(L($0.rawValue)).tag($0) } }
                    TextEditor(text: $draft.text).font(.system(.subheadline, design: .monospaced))
                        .frame(minHeight: 150).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if draft.kind == .array || draft.kind == .dictionary {
                    Section { Text(LilaCopy.localized("使用 JSON 或 XML plist 片段（包含 array 或 dict 标签）。嵌套数据与数字类型会保留。", "Use JSON or an XML plist fragment, including the array or dict tags. Nested data and numeric types are preserved.")).font(.footnote).foregroundStyle(.secondary) }
                } else if draft.kind == .data {
                    Section { Text(LilaCopy.localized("数据值使用 Base64 编码，或使用 json: 前缀加 JSON 文本。", "Data values use Base64 encoding, or a json: prefix followed by JSON text.")).font(.footnote).foregroundStyle(.secondary) }
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }
            .navigationTitle(L(draft.originalKey == nil ? "Add Field" : "Edit Field"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Stage")) {
                        do { try model.stage(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}
