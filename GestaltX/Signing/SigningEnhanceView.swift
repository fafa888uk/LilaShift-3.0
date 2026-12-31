// SPDX-License-Identifier: GPL-3.0-only
import PhotosUI
import SigningEngine
import SwiftUI
import UIKit

/// Sign-time enhancement draft held by the signing page.
/// Converted to `SigningEnhancements` at confirm time;
/// the preview under the toggles is computed from the same
/// value, so what is previewed is what gets signed.
struct SigningEnhanceDraft {
    var enable120Hz = false
    var increasedMemory = false
    var displayName = ""
    var iconPNG: Data?
    var plistEdits: [SigningPlistEdit] = []

    var enhancements: SigningEnhancements {
        let name = displayName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SigningEnhancements(
            enable120Hz: enable120Hz,
            increasedMemory: increasedMemory,
            displayName: name.isEmpty ? nil : name,
            iconPNG: iconPNG,
            plistEdits: plistEdits)
    }

    var isEmpty: Bool { enhancements.isEmpty }
}

/// Enhancement section inside the signing flow, shown once
/// an IPA is pending: 120 Hz, increased memory (with the
/// profile-grant state up front), rename, icon, the
/// Info.plist editor entry, batch entry and a live preview
/// of every change signing will write.
struct SigningEnhanceSection: View {
    @ObservedObject private var center = SigningCenter.shared
    @Binding var draft: SigningEnhanceDraft
    let memoryGrant: Bool?
    @State private var infoPlist: [String: Any]?
    @State private var showingEditor = false
    @State private var photoItem: PhotosPickerItem?
    @State private var problem = ""
    /// The chosen icon, decoded once per icon change (see the
    /// task below) instead of on every body pass — the signing
    /// center republishes often, and re-decoding the PNG each
    /// time was pure waste (PERF-AUDIT P2-3).
    @State private var iconPreview: UIImage?

    private var preview: (changes: [SigningEnhancementChange], error: String?) {
        guard let infoPlist else { return ([], nil) }
        do {
            return (try draft.enhancements.preview(infoPlist: infoPlist), nil)
        } catch {
            return ([], signingDescription(error))
        }
    }

    var body: some View {
        Group {
            Text(signCopy("签名增强（可选）", "Sign-time enhancements (optional)"))
                .font(.headline)
                .accessibilityIdentifier("signing-enhance-header")
            Toggle(signCopy("开启 120Hz 高刷（ProMotion）",
                            "Enable 120 Hz (ProMotion)"),
                   isOn: $draft.enable120Hz)
                .accessibilityIdentifier("signing-enhance-120hz")
            Toggle(signCopy("大内存（increased-memory-limit）",
                            "Increased memory (increased-memory-limit)"),
                   isOn: $draft.increasedMemory)
                .accessibilityIdentifier("signing-enhance-memory")
            if draft.increasedMemory {
                Text(memoryNote)
                    .font(.footnote)
                    .foregroundStyle(
                        memoryGrant == false
                            ? Color.orange : Color.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("signing-enhance-memory-note")
            }
            TextField(signCopy("新应用名称（留空不改名）",
                               "New app name (empty keeps original)"),
                      text: $draft.displayName)
                .accessibilityIdentifier("signing-enhance-name")
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(draft.iconPNG == nil
                        ? signCopy("更换图标（选一张图片）",
                                   "Replace icon (choose an image)")
                        : signCopy("已选新图标，点按更换",
                                   "New icon selected, tap to change"),
                      systemImage: "app.badge")
            }
            .accessibilityIdentifier("signing-enhance-icon")
            if draft.iconPNG != nil, let image = iconPreview {
                HStack(spacing: 12) {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text(signCopy("新图标预览（居中裁成正方形）",
                                  "New icon preview (center-cropped square)"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button(signCopy("移除", "Remove"), role: .destructive) {
                        draft.iconPNG = nil
                    }
                    .accessibilityIdentifier("signing-enhance-icon-remove")
                }
            }
            Button {
                showingEditor = true
            } label: {
                Label(draft.plistEdits.isEmpty
                        ? signCopy("编辑 Info.plist",
                                   "Edit Info.plist")
                        : signCopy("编辑 Info.plist（已改 \(draft.plistEdits.count) 项）",
                                   "Edit Info.plist (\(draft.plistEdits.count) edits)"),
                      systemImage: "list.bullet.rectangle")
            }
            .disabled(infoPlist == nil)
            .accessibilityIdentifier("signing-enhance-plist")
            NavigationLink {
                SigningBatchView()
            } label: {
                Label(signCopy("批量改名改图标签名",
                               "Batch rename, re-icon and sign"),
                      systemImage: "square.stack.3d.up")
            }
            .accessibilityIdentifier("signing-enhance-batch")
            if !problem.isEmpty {
                Text(problem).font(.footnote).foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if let error = preview.error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("signing-enhance-error")
            } else if !preview.changes.isEmpty || draft.increasedMemory {
                VStack(alignment: .leading, spacing: 4) {
                    Text(signCopy("签名前预览（以下改动会写入安装包）",
                                  "Pre-signing preview (written into the package)"))
                        .font(.footnote.bold())
                    ForEach(preview.changes, id: \.key) { change in
                        Text("\(change.key)：\(change.before ?? signCopy("（无）", "(absent)")) → \(change.after ?? signCopy("（删除）", "(deleted)"))")
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                    if draft.increasedMemory {
                        Text("\(SigningEnhancements.increasedMemoryKey)：→ true（entitlements）")
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .accessibilityIdentifier("signing-enhance-preview")
            }
            Text(signCopy("增强在签名前写入安装包并随签名生效：120Hz 写 CADisableMinimumFrameDurationOnPhone，只对支持 ProMotion 且应用本身按高刷渲染的场景有效；大内存需要描述文件授予 increased-memory-limit，没有权限会明确失败、不会静默跳过；改名会清掉各语言的旧名称覆盖；换图标替换主图标。续签会保留这些改动。安装后请打开应用验证实际效果。",
                          "Enhancements are written before signing and covered by the signature: 120 Hz sets CADisableMinimumFrameDurationOnPhone and only helps where the app renders at high refresh on a ProMotion display; increased memory needs the profile to grant increased-memory-limit and fails clearly without it, never silently; renaming clears localised name overrides; the icon replaces the primary icon. Renewal keeps these changes. Open the app after install to verify."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task(id: center.overview.pendingImport) {
            let pending = center.overview.pendingImport
            infoPlist = nil
            guard pending != nil else { return }
            let fresh = await center.pendingInfoPlist()
            guard !Task.isCancelled, pending == center.overview.pendingImport else { return }
            infoPlist = fresh
        }
        .task(id: photoItem) {
            guard let item = photoItem else { return }
            await loadIcon(item)
        }
        .task(id: draft.iconPNG) {
            // Decode once per icon change (including a draft
            // that arrives with an icon already set), never per
            // body pass (PERF-AUDIT P2-3).
            iconPreview = draft.iconPNG.flatMap { UIImage(data: $0) }
        }
        .sheet(isPresented: $showingEditor) {
            if let infoPlist {
                SigningPlistEditorView(infoPlist: infoPlist,
                                       edits: $draft.plistEdits)
            }
        }
    }

    private var memoryNote: String {
        switch memoryGrant {
        case .some(true):
            return signCopy("当前描述文件已授予 increased-memory-limit，签名时会注入大内存权限（扩展不注入）。",
                            "The current profile grants increased-memory-limit; it will be injected for the main app only.")
        case .some(false):
            return signCopy("警告：当前描述文件没有授予 increased-memory-limit。保持开启将明确失败且不安装；请关闭大内存，或换带该权限的证书与描述文件。",
                            "Warning: the current profile does not grant increased-memory-limit. Signing will fail clearly and install nothing; turn this off or use material that grants it.")
        case .none:
            return signCopy("尚不能确认描述文件是否授予 increased-memory-limit（可能要登录 Apple ID 申请后才知道）；签名时会校验，没有权限将明确失败且不安装。",
                            "The memory grant cannot be confirmed yet (an Apple ID profile may be fetched at signing); signing checks it and fails clearly without the grant.")
        }
    }

    private func loadIcon(_ item: PhotosPickerItem) async {
        guard let pending = center.overview.pendingImport else { return }
        problem = ""
        do {
            let selected = try await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled, item == photoItem, pending == center.overview.pendingImport else { return }
            guard let data = selected, let png = Self.squareIconPNG(from: data) else {
                problem = signCopy("这张图片读不出来或无法转成图标，请换一张。",
                                   "That image could not be read as an icon; choose another.")
                return
            }
            try SigningEnhancements(iconPNG: png).validate()
            draft.iconPNG = png
        } catch {
            guard !Task.isCancelled, item == photoItem, pending == center.overview.pendingImport else { return }
            problem = signingDescription(error)
        }
    }

    /// Center-crop to a square and cap at 1024 px, then PNG.
    /// The signing core re-validates the result, so a bad
    /// conversion fails here by name, not at install.
    static func squareIconPNG(from data: Data) -> Data? {
        guard let image = UIImage(data: data), let cg = image.cgImage
        else { return nil }
        let side = min(cg.width, cg.height)
        guard side >= 120 else { return nil }
        let rect = CGRect(x: (cg.width - side) / 2,
                          y: (cg.height - side) / 2,
                          width: side, height: side)
        guard let cropped = cg.cropping(to: rect) else { return nil }
        let target = min(side, 1024)
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: target, height: target))
        let rendered = renderer.image { _ in
            UIImage(cgImage: cropped).draw(
                in: CGRect(x: 0, y: 0, width: target, height: target))
        }
        return rendered.pngData()
    }
}

/// Info.plist editor: every top-level key with its value,
/// tap to modify or delete, add new keys, format checked
/// before an edit is accepted. Edits are staged into the
/// draft and applied at signing; the section preview shows
/// the exact result. Nested dictionaries / mixed arrays are
/// shown read-only rather than guessed at.
struct SigningPlistEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let infoPlist: [String: Any]
    @Binding var edits: [SigningPlistEdit]
    @State private var editing: EditingKey?
    @State private var addingKey = false

    private struct EditingKey: Identifiable {
        let key: String
        var id: String { key }
    }

    private var keys: [String] {
        var all = Set(infoPlist.keys)
        for edit in edits { all.insert(edit.key) }
        return all.sorted()
    }

    private func currentValue(_ key: String) -> String {
        if let edit = edits.first(where: { $0.key == key }) {
            return edit.value?.displayText
                ?? signCopy("（签名时删除）", "(deleted at signing)")
        }
        guard let raw = infoPlist[key] else {
            return signCopy("（无）", "(absent)")
        }
        return SigningEnhancements.describe(raw)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(keys, id: \.self) { key in
                        Button {
                            editing = EditingKey(key: key)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(key).font(.footnote.monospaced())
                                    if SigningEnhancements.protectedKeys.contains(key) {
                                        Text(signCopy("不可改", "locked"))
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                    if edits.contains(where: { $0.key == key }) {
                                        Text(signCopy("已改", "edited"))
                                            .font(.caption)
                                            .foregroundStyle(.blue)
                                    }
                                }
                                Text(currentValue(key))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .disabled(SigningEnhancements.protectedKeys.contains(key))
                        .accessibilityIdentifier("signing-plist-key")
                    }
                }
                if !edits.isEmpty {
                    Section {
                        Button(signCopy("清除全部 Info.plist 修改",
                                        "Clear all Info.plist edits"),
                               role: .destructive) { edits = [] }
                            .accessibilityIdentifier("signing-plist-clear")
                    }
                }
            }
            .navigationTitle("Info.plist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(signCopy("完成", "Done")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(signCopy("新增键", "Add key")) { addingKey = true }
                        .accessibilityIdentifier("signing-plist-add")
                }
            }
            .sheet(item: $editing) { target in
                SigningPlistEditView(
                    key: target.key,
                    original: infoPlist[target.key],
                    staged: edits.first(where: { $0.key == target.key })) { edit in
                    edits.removeAll { $0.key == target.key }
                    if let edit { edits.append(edit) }
                }
            }
            .sheet(isPresented: $addingKey) {
                SigningPlistAddView(existing: Set(keys)) { edit in
                    edits.removeAll { $0.key == edit.key }
                    edits.append(edit)
                }
            }
        }
    }
}

/// Edit one key: type picker, value text, format check on
/// save, delete-key and restore-original actions.
private struct SigningPlistEditView: View {
    @Environment(\.dismiss) private var dismiss
    let key: String
    let original: Any?
    let staged: SigningPlistEdit?
    let save: (SigningPlistEdit?) -> Void
    @State private var kind: SigningPlistValue.Kind = .string
    @State private var text = ""
    @State private var problem = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(key).font(.footnote.monospaced())
                        .textSelection(.enabled)
                    Picker(signCopy("类型", "Type"), selection: $kind) {
                        Text(signCopy("文本", "String"))
                            .tag(SigningPlistValue.Kind.string)
                        Text(signCopy("布尔（true/false）", "Bool (true/false)"))
                            .tag(SigningPlistValue.Kind.bool)
                        Text(signCopy("整数", "Integer"))
                            .tag(SigningPlistValue.Kind.int)
                        Text(signCopy("小数", "Number"))
                            .tag(SigningPlistValue.Kind.double)
                        Text(signCopy("文本数组（一行一项）",
                                       "String array (one per line)"))
                            .tag(SigningPlistValue.Kind.stringArray)
                    }
                    .accessibilityIdentifier("signing-plist-kind")
                    TextField(signCopy("值", "Value"), text: $text,
                              axis: .vertical)
                        .lineLimit(1...8)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("signing-plist-value")
                    if !problem.isEmpty {
                        Text(problem).font(.footnote).foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                Section {
                    Button(signCopy("保存修改", "Save edit")) { saveEdit() }
                        .accessibilityIdentifier("signing-plist-save")
                    Button(signCopy("签名时删除这个键",
                                    "Delete this key at signing"),
                           role: .destructive) {
                        save(SigningPlistEdit(key: key, value: nil))
                        dismiss()
                    }
                    .accessibilityIdentifier("signing-plist-delete")
                    if staged != nil {
                        Button(signCopy("恢复原值（取消修改）",
                                        "Restore original (undo edit)")) {
                            save(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(signCopy("编辑键", "Edit key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(signCopy("取消", "Cancel")) { dismiss() }
                }
            }
            .onAppear { seed() }
        }
        .presentationDetents([.medium, .large])
    }

    private func seed() {
        if let staged, let value = staged.value {
            kind = value.kind
            text = value.kind == .stringArray
                ? value.displayText.replacingOccurrences(of: ", ", with: "\n")
                : value.displayText
        } else if let original,
                  let value = SigningPlistValue(plistObject: original) {
            kind = value.kind
            text = value.kind == .stringArray
                ? value.displayText.replacingOccurrences(of: ", ", with: "\n")
                : value.displayText
        }
    }

    private func saveEdit() {
        do {
            let value = try SigningPlistValue.parse(text, kind: kind, key: key)
            save(SigningPlistEdit(key: key, value: value))
            dismiss()
        } catch {
            problem = signingDescription(error)
        }
    }
}

/// Add a brand-new key with the same format checks.
private struct SigningPlistAddView: View {
    @Environment(\.dismiss) private var dismiss
    let existing: Set<String>
    let save: (SigningPlistEdit) -> Void
    @State private var key = ""
    @State private var kind: SigningPlistValue.Kind = .string
    @State private var text = ""
    @State private var problem = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(signCopy("键名", "Key"), text: $key)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("signing-plist-new-key")
                    Picker(signCopy("类型", "Type"), selection: $kind) {
                        Text(signCopy("文本", "String"))
                            .tag(SigningPlistValue.Kind.string)
                        Text(signCopy("布尔（true/false）", "Bool (true/false)"))
                            .tag(SigningPlistValue.Kind.bool)
                        Text(signCopy("整数", "Integer"))
                            .tag(SigningPlistValue.Kind.int)
                        Text(signCopy("小数", "Number"))
                            .tag(SigningPlistValue.Kind.double)
                        Text(signCopy("文本数组（一行一项）",
                                       "String array (one per line)"))
                            .tag(SigningPlistValue.Kind.stringArray)
                    }
                    TextField(signCopy("值", "Value"), text: $text,
                              axis: .vertical)
                        .lineLimit(1...8)
                        .autocorrectionDisabled()
                    if !problem.isEmpty {
                        Text(problem).font(.footnote).foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                Section {
                    Button(signCopy("新增并暂存", "Add and stage")) { add() }
                        .accessibilityIdentifier("signing-plist-add-save")
                }
            }
            .navigationTitle(signCopy("新增键", "Add key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(signCopy("取消", "Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard !existing.contains(trimmed) else {
                throw SigningEnhancementError.duplicateKey(trimmed)
            }
            // validate() runs the key rules (protected keys
            // included) before anything is staged.
            try SigningEnhancements(
                plistEdits: [SigningPlistEdit(key: trimmed, value: nil)])
                .validate()
            let value = try SigningPlistValue.parse(text, kind: kind,
                                                    key: trimmed)
            save(SigningPlistEdit(key: trimmed, value: value))
            dismiss()
        } catch {
            problem = signingDescription(error)
        }
    }
}

/// Batch page: pick several IPAs, one unified name template
/// and/or icon (plus 120 Hz / memory), then sign and install
/// each in turn. Every item's outcome is listed; a failure
/// never stops or hides the rest.
struct SigningBatchView: View {
    @ObservedObject private var center = SigningCenter.shared
    @State private var urls: [URL] = []
    @State private var picking = false
    @State private var nameTemplate = ""
    @State private var enable120Hz = false
    @State private var increasedMemory = false
    @State private var iconPNG: Data?
    /// Decoded once per icon change, not per body pass
    /// (PERF-AUDIT P2-3).
    @State private var iconPreview: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var results: [SigningCenter.BatchResult] = []
    @State private var problem = ""
    @State private var running = false

    var body: some View {
        Form {
            Section {
                Button {
                    picking = true
                } label: {
                    Label(urls.isEmpty
                            ? signCopy("选择多个 IPA", "Choose IPAs")
                            : signCopy("已选 \(urls.count) 个 IPA，点按重选",
                                       "\(urls.count) IPAs selected, tap to reselect"),
                          systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("signing-batch-pick")
                ForEach(urls, id: \.path) { url in
                    Text(url.lastPathComponent)
                        .font(.footnote.monospaced())
                        .lineLimit(1)
                }
            } header: {
                Text(signCopy("批量应用", "Batch apps"))
            }
            Section {
                TextField(signCopy("统一名称（{name} 原名，{n} 序号；留空不改名）",
                                   "Unified name ({name} original, {n} index; empty keeps names)"),
                          text: $nameTemplate)
                    .accessibilityIdentifier("signing-batch-template")
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(iconPNG == nil
                            ? signCopy("统一图标（选一张图片）",
                                       "Unified icon (choose an image)")
                            : signCopy("已选统一图标，点按更换",
                                       "Unified icon selected, tap to change"),
                          systemImage: "app.badge")
                }
                .accessibilityIdentifier("signing-batch-icon")
                if iconPNG != nil, let image = iconPreview {
                    HStack(spacing: 12) {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Spacer()
                        Button(signCopy("移除图标", "Remove icon"),
                               role: .destructive) { self.iconPNG = nil }
                    }
                }
                Toggle(signCopy("全部开启 120Hz 高刷",
                                "Enable 120 Hz for all"),
                       isOn: $enable120Hz)
                    .accessibilityIdentifier("signing-batch-120hz")
                Toggle(signCopy("全部开启大内存（需描述文件授权）",
                                "Increased memory for all (profile grant required)"),
                       isOn: $increasedMemory)
                    .accessibilityIdentifier("signing-batch-memory")
                if !problem.isEmpty {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            } header: {
                Text(signCopy("统一增强", "Unified enhancements"))
            }
            Section {
                Text(signCopy("仅按原包名处理。需要更改包名或批次内包名重复的后续项目会跳过，请单独确认。",
                              "Original identifiers only. Items needing a rename and later duplicates are skipped for individual review."))
                    .font(.footnote).foregroundStyle(.secondary)
                if center.overview.installPairingRecordPresent != true {
                    NavigationLink { PairingManagementView() } label: {
                        Text(center.overview.installChannelStatus)
                    }
                }
                Button(signCopy("开始批量签名并安装",
                                "Start batch sign and install")) {
                    start()
                }
                .disabled(urls.isEmpty || running || center.busy || center.overviewStale
                          || center.overview.installPairingRecordPresent != true
                          || (center.overview.certificateExpiry ?? .distantPast) <= Date())
                .accessibilityIdentifier("signing-batch-start")
                if running || center.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(center.message.isEmpty
                                ? signCopy("正在处理…", "Working…")
                                : center.message)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("signing-batch-progress")
                }
                ForEach(results) { result in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(result.name,
                              systemImage: result.succeeded
                                ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(result.succeeded
                                ? Color.primary : Color.red)
                        Text(result.detail)
                            .font(.footnote).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .accessibilityIdentifier("signing-batch-result")
                }
            }
        }
        .task { await center.readOverview() }
        .navigationTitle(signCopy("批量改名改图标签名",
                                  "Batch rename, re-icon and sign"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking) {
            SigningFilePicker(allowsMultipleSelection: true) { picked in
                let ipas = picked.filter { SigningIntake.app.accepts($0) }
                if ipas.count != picked.count {
                    problem = signCopy("已忽略非 IPA 文件，只保留 \(ipas.count) 个 IPA。",
                                       "Non-IPA files were ignored; \(ipas.count) IPAs kept.")
                } else {
                    problem = ""
                }
                urls = ipas
                results = []
            }
            .ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                problem = ""
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let png = SigningEnhanceSection.squareIconPNG(from: data)
                    else {
                        problem = signCopy("这张图片读不出来或无法转成图标，请换一张。",
                                           "That image could not be read as an icon; choose another.")
                        return
                    }
                    try SigningEnhancements(iconPNG: png).validate()
                    iconPNG = png
                } catch {
                    problem = signingDescription(error)
                }
            }
        }
        .task(id: iconPNG) {
            iconPreview = iconPNG.flatMap { UIImage(data: $0) }
        }
    }

    private func start() {
        running = true
        results = []
        let enhancements = SigningEnhancements(
            enable120Hz: enable120Hz,
            increasedMemory: increasedMemory,
            iconPNG: iconPNG)
        let template = nameTemplate
            .trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            results = await center.installBatch(
                urls: urls,
                nameTemplate: template.isEmpty ? nil : template,
                enhancements: enhancements)
            running = false
        }
    }
}
