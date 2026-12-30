// SPDX-License-Identifier: GPL-3.0-only
// Font installer (5.8.0), deliberately downgraded to what is
// really possible: import a ttf/otf/ttc, parse its PostScript
// and family names with CoreText, preview it after a
// process-scope registration, then attempt a persistent
// (system-wide) registration and report the outcome honestly.
// Persistent registration needs the font-install entitlement;
// without it the attempt fails and this page says the current
// signature cannot install fonts system-wide. Installed fonts
// are for apps that let you pick a font — they do not change
// the system UI font, and replacing the system font is not
// feasible on iOS 26/27. This page never writes
// Library/Fonts/Managed and never touches AddedFontCache.
import Combine
import CoreText
import Dispatch
import Foundation
import SwiftUI
import UniformTypeIdentifiers

private func fontText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

// MARK: - Models

struct FontFaceInfo: Identifiable, Equatable, Sendable {
    var postScriptName: String
    var familyName: String
    var styleName: String
    var id: String { postScriptName }
}

struct FontInstallRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    /// File name inside Documents/ImportedFonts.
    var fileName: String
    var faces: [FontFaceInfo]
    var importedAt: Date
    /// True only when CTFontManagerRegisterFontURLs(.persistent)
    /// actually returned success for this file.
    var persistentInstalled: Bool
    var lastAttemptMessage: String
}

extension FontFaceInfo: Codable {}

// MARK: - CoreText helpers

enum FontInstaller {
    static let maxFontBytes = 64 * 1024 * 1024
    private static let recordsKey = "FunTools.fontInstallRecords.v1"
    static let allowedExtensions: Set<String> = ["ttf", "otf", "ttc"]
    /// Archive extensions the picker now lets through so the
    /// user gets this message instead of a greyed-out file.
    static let archiveExtensions: Set<String> = ["zip", "rar"]
    static var archiveMessage: String {
        fontText("这是压缩包，请先在『文件』App 里解压，再选里面的 .ttf / .otf / .ttc 文件。",
                 "This is an archive file. Unzip it in the Files app first, then pick the .ttf / .otf / .ttc file inside.")
    }

    static var fontsFolder: URL {
        FunToolsPaths.documents.appendingPathComponent("ImportedFonts", isDirectory: true)
    }

    private static func fail(_ chinese: String, _ english: String) -> FunToolsError {
        .zh(chinese, english)
    }

    /// Copies the picked font into Documents/ImportedFonts and
    /// parses its faces. Throws with a concrete reason when the
    /// file is not a usable font.
    static func importFont(_ pickedURL: URL) throws -> FontInstallRecord {
        let ext = pickedURL.pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else {
            if archiveExtensions.contains(ext) {
                throw fail("这是压缩包，请先在『文件』App 里解压，再选里面的 .ttf / .otf / .ttc 文件。",
                           "This is an archive file. Unzip it in the Files app first, then pick the .ttf / .otf / .ttc file inside.")
            }
            throw fail("只支持 ttf / otf / ttc 字体文件，当前文件扩展名是 .\(ext.isEmpty ? "（无）" : ext)。",
                       "Only ttf / otf / ttc font files are supported; this file's extension is .\(ext.isEmpty ? "(none)" : ext).")
        }
        let data = try FunToolsPaths.readPicked(pickedURL)
        guard !data.isEmpty, data.count <= maxFontBytes else {
            throw fail("字体文件大小异常（\(FunToolsPaths.bytes(Int64(data.count)))，上限 \(FunToolsPaths.bytes(Int64(maxFontBytes)))），未导入。",
                       "Font file size is abnormal (\(FunToolsPaths.bytes(Int64(data.count))), limit \(FunToolsPaths.bytes(Int64(maxFontBytes)))); not imported.")
        }
        try FunToolsPaths.ensure(fontsFolder)
        let id = UUID()
        let safeBase = pickedURL.deletingPathExtension().lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
        let fileName = "\(id.uuidString)-\(safeBase).\(ext)"
        let target = fontsFolder.appendingPathComponent(fileName)
        try data.write(to: target, options: .atomic)
        do {
            let faces = try parseFaces(at: target)
            return FontInstallRecord(
                id: id, fileName: fileName, faces: faces,
                importedAt: Date(), persistentInstalled: false,
                lastAttemptMessage: "")
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    static func parseFaces(at url: URL) throws -> [FontFaceInfo] {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
                as? [CTFontDescriptor], !descriptors.isEmpty else {
            throw fail("无法从该文件解析出任何字体面（PostScript 名为空）。",
                       "No font faces could be parsed from this file (empty PostScript name).")
        }
        var faces: [FontFaceInfo] = []
        var seen = Set<String>()
        for descriptor in descriptors {
            let postScript = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String ?? ""
            guard !postScript.isEmpty, seen.insert(postScript).inserted else { continue }
            let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String ?? postScript
            let style = CTFontDescriptorCopyAttribute(descriptor, kCTFontStyleNameAttribute) as? String ?? ""
            faces.append(FontFaceInfo(postScriptName: postScript,
                                      familyName: family, styleName: style))
        }
        guard !faces.isEmpty else {
            throw fail("无法从该文件解析出任何字体面（PostScript 名为空）。",
                       "No font faces could be parsed from this file (empty PostScript name).")
        }
        return faces
    }

    private static func describeErrors(_ errors: [Error]) -> String {
        errors.map { error in
            let nsError = error as NSError
            return "\(nsError.domain) \(nsError.code)：\(nsError.localizedDescription)"
        }.joined(separator: "；")
    }

    // CTFontManager error classification (CTFontManagerErrors.h).
    // Failures are matched by domain + code, never by localized
    // description text: descriptions are locale-dependent, and the
    // old "already" substring check never matched on Chinese
    // systems, misreporting already-registered fonts as failures.
    private static let fontManagerErrorDomain = "com.apple.CoreText.CTFontManagerErrorDomain"
    /// kCTFontManagerErrorAlreadyRegistered: the font is already
    /// registered in this scope, so it stays usable for preview.
    private static let fontManagerErrorAlreadyRegistered = 105
    /// kCTFontManagerErrorDuplicatedName: a font with the same
    /// PostScript name is already installed on the system.
    private static let fontManagerErrorDuplicatedName = 305

    private static func isFontManagerError(_ error: NSError, code: Int) -> Bool {
        error.domain == fontManagerErrorDomain && error.code == code
    }

    /// iOS registration handler form: errors arrive through the
    /// handler, not an out-parameter. Returns (ok, error detail).
    /// The iOS form returns Void; the outcome arrives through the
    /// handler (asynchronously for persistent scope, where the
    /// system may ask the user). Wait for it off the main thread;
    /// on the main thread (process-scope preview) the handler is
    /// delivered synchronously.
    private static func register(_ url: URL, scope: CTFontManagerScope) -> (Bool, String) {
        let outcome = registerDetailed(url, scope: scope)
        return (outcome.ok, outcome.detail)
    }

    /// Registration that also hands back the raw handler errors,
    /// so callers can classify failures by error domain + code
    /// instead of by localized description text.
    private static func registerDetailed(_ url: URL, scope: CTFontManagerScope)
        -> (ok: Bool, detail: String, errors: [NSError]) {
        var detail: String?
        var rawErrors: [NSError] = []
        let semaphore = DispatchSemaphore(value: 0)
        CTFontManagerRegisterFontURLs([url as CFURL] as CFArray, scope, true) { errors, done in
            if done {
                rawErrors = errors as? [NSError] ?? []
                detail = describeErrors(rawErrors)
                semaphore.signal()
            }
            return true
        }
        if detail == nil, !Thread.isMainThread {
            _ = semaphore.wait(timeout: .now() + 120)
        }
        guard let detail else {
            return (false, fontText("注册结果未在时限内返回。", "Registration did not report back in time."), [])
        }
        return (detail.isEmpty, detail, rawErrors)
    }

    private static func unregister(_ url: URL, scope: CTFontManagerScope) -> (Bool, String) {
        var detail: String?
        let semaphore = DispatchSemaphore(value: 0)
        CTFontManagerUnregisterFontURLs([url as CFURL] as CFArray, scope) { errors, done in
            if done {
                detail = describeErrors(errors as? [NSError] ?? [])
                semaphore.signal()
            }
            return true
        }
        if detail == nil, !Thread.isMainThread {
            _ = semaphore.wait(timeout: .now() + 120)
        }
        guard let detail else {
            return (false, fontText("注销结果未在时限内返回。", "Unregistration did not report back in time."))
        }
        return (detail.isEmpty, detail)
    }

    /// Outcome of a process-scope preview registration, classified
    /// by CTFontManager error domain + code.
    enum PreviewRegistration {
        /// Registered just now, or already registered in process
        /// scope — either way the font is usable for preview.
        case usable
        /// Registration was refused only because the font's name
        /// duplicates a system-installed font (305). That is a
        /// name clash with the system library, not a broken file.
        case duplicatedSystemName
        /// Any other failure; the payload is the per-error detail
        /// string produced by describeErrors.
        case failed(String)
    }

    /// Process-scope registration for in-app preview only.
    /// An "already registered" (105) outcome still leaves the
    /// font usable for preview, so it is reported as usable.
    static func registerForPreview(_ url: URL) -> PreviewRegistration {
        let outcome = registerDetailed(url, scope: .process)
        if outcome.ok { return .usable }
        let errors = outcome.errors
        if !errors.isEmpty,
           errors.allSatisfy({ isFontManagerError($0, code: fontManagerErrorAlreadyRegistered) }) {
            return .usable
        }
        if !errors.isEmpty,
           errors.contains(where: { isFontManagerError($0, code: fontManagerErrorDuplicatedName) }),
           errors.allSatisfy({
               isFontManagerError($0, code: fontManagerErrorAlreadyRegistered)
                   || isFontManagerError($0, code: fontManagerErrorDuplicatedName)
           }) {
            return .duplicatedSystemName
        }
        return .failed(outcome.detail.isEmpty
            ? fontText("进程内注册失败（无错误详情）。", "Process-scope registration failed (no error detail).")
            : outcome.detail)
    }

    static func unregisterPreview(_ url: URL) {
        _ = unregister(url, scope: .process)
    }

    /// Attempts persistent (system-wide) registration and
    /// reports the real outcome. Success means other apps that
    /// offer font picking can use the font; failure almost
    /// always means this build's signature lacks the
    /// font-install entitlement.
    static func attemptPersistentInstall(_ url: URL) -> (installed: Bool, message: String) {
        let (ok, detail) = register(url, scope: .persistent)
        if ok {
            return (true, fontText("系统级注册成功：支持选字体的 App 现在可以使用该字体（设置 → 通用 → 字体 中也可查看）。系统界面字体不会改变。",
                                   "System-wide registration succeeded: apps that offer font picking can now use this font (also visible in Settings → General → Fonts). The system UI font does not change."))
        }
        let suffix = detail.isEmpty ? "" : fontText("错误详情：\(detail)。", "Error detail: \(detail).")
        return (false, fontText("系统级注册失败。persistent 注册需要字体安装 entitlement，当前签名不支持系统级安装，因此该字体只能在本页预览、不能供其他 App 使用。\(suffix)",
                                "System-wide registration failed. Persistent registration needs the font-install entitlement, which the current signature does not carry, so this font can only be previewed here and cannot be used by other apps. \(suffix)"))
    }

    static func attemptPersistentUninstall(_ url: URL) -> (removed: Bool, message: String) {
        let (ok, detail) = unregister(url, scope: .persistent)
        if ok {
            return (true, fontText("已注销系统级注册。", "System-wide registration removed."))
        }
        return (false, fontText("注销失败\(detail.isEmpty ? "" : "：\(detail)")。请到设置 → 通用 → 字体 手动移除。",
                                "Unregister failed\(detail.isEmpty ? "" : ": \(detail)"). Remove it manually in Settings → General → Fonts."))
    }

    /// Family names the system currently reports as available.
    static func availableFamilyNames() -> Set<String> {
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        return Set(names)
    }

    // MARK: Records (UserDefaults)

    static func loadRecords() -> [FontInstallRecord] {
        guard let data = UserDefaults.standard.data(forKey: recordsKey),
              let records = try? JSONDecoder().decode([FontInstallRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.importedAt > $1.importedAt }
    }

    static func saveRecords(_ records: [FontInstallRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: recordsKey)
        }
    }

    static func fileURL(for record: FontInstallRecord) -> URL {
        fontsFolder.appendingPathComponent(record.fileName)
    }

    /// Deletes the local copy and its record. This does NOT
    /// uninstall a system-wide registration — that is done in
    /// Settings → General → Fonts (or the unregister attempt).
    static func deleteLocalCopy(_ record: FontInstallRecord) throws {
        let url = fileURL(for: record)
        unregisterPreview(url)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - View

@MainActor
private final class FontInstallerRunner: ObservableObject {
    @Published var busy = false
    @Published var status: String?
    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                          done: @escaping @MainActor (T) -> Void) {
        guard !busy else {
            status = LilaCopy.localized("上一项还在处理中，请等它完成后再试，本次操作未执行。",
                                        "The previous item is still processing; wait for it to finish. This action was not run.")
            return
        }
        busy = true
        Task {
            let result: Result<T, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try work()) } catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success(let value): done(value)
            case .failure(let error): status = PickedFileFeedback.describe(error)
            }
        }
    }
}

struct FunFontInstallerView: View {
    @StateObject private var runner = FontInstallerRunner()
    @State private var records: [FontInstallRecord] = []
    @State private var availableFamilies: Set<String> = []
    @State private var picking = false
    @State private var previewRecordID: UUID?
    @State private var previewOutcome: FontInstaller.PreviewRegistration?
    @State private var pendingDelete: FontInstallRecord?

    private var previewRecord: FontInstallRecord? {
        records.first { $0.id == previewRecordID }
    }

    /// Preview-section banner text, split by registration
    /// outcome: a duplicated system font name (305) gets its own
    /// qualitative copy instead of the generic failure banner.
    private var previewBanner: String? {
        switch previewOutcome {
        case .duplicatedSystemName:
            return fontText("该字体与系统已装字体同名，无法重复注册预览。下方可能回退为系统字体渲染。",
                            "This font has the same name as a font already installed on the system, so it cannot be registered again for preview. Text below may fall back to a system font.")
        case .failed(let detail):
            return fontText("预览注册失败：\(detail)。下方可能回退为系统字体渲染。",
                            "Preview registration failed: \(detail). Text below may fall back to a system font.")
        case .usable, .none:
            return nil
        }
    }

    var body: some View {
        List {
            Section {
                Text(fontText("导入 ttf / otf / ttc 字体：解析 PostScript 名与家族名、在本页预览，并尝试系统级（persistent）注册。注册成功后供支持选字体的 App 使用，不改变系统界面字体；系统字体替换在 iOS 26/27 不可行，本页不做、也不宣传。系统级注册需要字体安装 entitlement，当前签名若不具备会如实报告失败。",
                              "Import a ttf / otf / ttc font: parse its PostScript and family names, preview it here, and attempt system-wide (persistent) registration. On success, apps that offer font picking can use it; the system UI font does not change. Replacing the system font is not feasible on iOS 26/27 — this page does not do it or claim to. System-wide registration needs the font-install entitlement; if the current signature lacks it, the failure is reported as-is."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section(fontText("导入字体", "Import font")) {
                Button { picking = true } label: {
                    Label(fontText("选择 ttf / otf / ttc 并导入", "Pick a ttf / otf / ttc font"),
                          systemImage: "textformat")
                }
                .disabled(runner.busy)
                Button { refreshAvailability() } label: {
                    Label(fontText("刷新系统字体列表对照", "Refresh system font comparison"),
                          systemImage: "arrow.clockwise")
                }
                .disabled(runner.busy)
                Text(fontText("从微信 / 浏览器下载的字体多为压缩包：先在「文件」App 里解压，确认扩展名是 .ttf / .otf / .ttc 再选。",
                              "Fonts downloaded from WeChat or a browser usually arrive as an archive: unzip it in the Files app first, and make sure the file extension is .ttf / .otf / .ttc before picking it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if runner.busy { ProgressView() }
            }

            if let record = previewRecord {
                Section(fontText("预览", "Preview")) {
                    if let previewBanner {
                        Text(previewBanner)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    ForEach(record.faces) { face in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(face.familyName)\(face.styleName.isEmpty ? "" : " · \(face.styleName)")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(face.postScriptName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(fontText("紫序 LilaShift 字体预览 0123456789",
                                          "LilaShift font preview 紫序 0123456789"))
                                .font(.custom(face.postScriptName, size: 22))
                            Text(fontText("敏捷的棕色狐狸跳过懒狗。AaBbCcDdEeFfGg",
                                          "The quick brown fox jumps over the lazy dog."))
                                .font(.custom(face.postScriptName, size: 17))
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section(fontText("已导入字体（\(records.count)）", "Imported fonts (\(records.count))")) {
                if records.isEmpty && !runner.busy {
                    Text(fontText("暂无导入记录。导入后这里会列出家族名、PostScript 名与系统级注册结果。",
                                  "No imports yet. Imported fonts list their family, PostScript names and system-wide registration result here."))
                        .foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.faces.first?.familyName ?? record.fileName)
                            .font(.headline)
                        Text(record.faces.map(\.postScriptName).joined(separator: ", "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(fontText("\(record.importedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.persistentInstalled ? "已系统级注册" : "未系统级安装（仅本页预览）") · 系统字体列表中\(record.faces.contains { availableFamilies.contains($0.familyName) } ? "可见该家族" : "未见该家族")",
                                      "\(record.importedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.persistentInstalled ? "registered system-wide" : "not installed system-wide (preview only)") · family \(record.faces.contains { availableFamilies.contains($0.familyName) } ? "visible" : "not visible") in the system font list"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !record.lastAttemptMessage.isEmpty {
                            Text(record.lastAttemptMessage)
                                .font(.caption)
                                .foregroundStyle(record.persistentInstalled ? Color.secondary : Color.orange)
                        }
                        HStack(spacing: 16) {
                            Button(fontText("预览", "Preview")) { showPreview(record) }
                            if !record.persistentInstalled {
                                Button(fontText("尝试系统级安装", "Try system-wide install")) {
                                    attemptInstall(record)
                                }
                            } else {
                                Button(fontText("尝试注销", "Try unregister")) {
                                    attemptUninstall(record)
                                }
                            }
                            Button(fontText("删除本地副本", "Delete local copy"), role: .destructive) {
                                pendingDelete = record
                            }
                        }
                        .font(.subheadline)
                        .disabled(runner.busy)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section(fontText("卸载引导", "Uninstall guide")) {
                Text(fontText("已系统级注册的字体到 设置 → 通用 → 字体 中移除（点进字体后删除/移除）。上方「删除本地副本」只删紫序文档里的字体文件与本页记录，不会卸载系统级注册；「尝试注销」失败时同样走系统设置移除。",
                              "Remove system-wide registered fonts in Settings → General → Fonts (open the font, then delete/remove). \"Delete local copy\" above only removes the font file in LilaShift's Documents and this page's record — it does not uninstall a system-wide registration; if \"Try unregister\" fails, use Settings as well."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let status = runner.status, !status.isEmpty {
                Section { Text(status).font(.subheadline) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(fontText("字体安装器", "Font Installer"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            records = FontInstaller.loadRecords()
            refreshAvailability()
        }
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: Self.fontContentTypes) { result in
            let url: URL
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择字体文件", englishAction: "Picking a font file") {
                    runner.status = message
                }
                return
            case .success(let picked):
                // Archives are pickable now (see fontContentTypes);
                // answer them here with the unzip-first message
                // instead of the generic unsupported-format one.
                if FontInstaller.archiveExtensions.contains(picked.pathExtension.lowercased()) {
                    runner.status = FontInstaller.archiveMessage
                    return
                }
                if let message = PickedFileFeedback.validate(
                    picked, chineseAction: "导入字体", englishAction: "Font import",
                    allowedExtensions: FontInstaller.allowedExtensions) {
                    runner.status = message
                    return
                }
                url = picked
            }
            runner.run({ try FontInstaller.importFont(url) }) { record in
                records.insert(record, at: 0)
                FontInstaller.saveRecords(records)
                runner.status = fontText("已导入 \(record.faces.count) 个字体面：\(record.faces.map(\.postScriptName).joined(separator: ", "))。点「尝试系统级安装」进行 persistent 注册，或先预览。",
                                         "Imported \(record.faces.count) face(s): \(record.faces.map(\.postScriptName).joined(separator: ", ")). Tap \"Try system-wide install\" for persistent registration, or preview first.")
                showPreview(record)
                refreshAvailability()
            }
        }
        .confirmationDialog(fontText("删除本地副本？", "Delete local copy?"),
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            if let record = pendingDelete {
                Button(fontText("确认删除", "Delete"), role: .destructive) {
                    pendingDelete = nil
                    runner.run({ try FontInstaller.deleteLocalCopy(record); return record.id }) { (id: UUID) in
                        records.removeAll { $0.id == id }
                        FontInstaller.saveRecords(records)
                        if previewRecordID == id { previewRecordID = nil }
                        runner.status = fontText("已删除本地副本与记录。系统级注册（如有）未动，请到设置 → 通用 → 字体 移除。",
                                                 "Local copy and record deleted. Any system-wide registration is untouched; remove it in Settings → General → Fonts.")
                        refreshAvailability()
                    }
                }
            }
            Button(fontText("取消", "Cancel"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(fontText("只删除紫序文档里的字体文件与本页记录，不卸载系统级注册。",
                          "Only the font file in LilaShift's Documents and this page's record are deleted; system-wide registration is not uninstalled."))
        }
    }

    private static var fontContentTypes: [UTType] {
        var types: [UTType] = [.font]
        for ext in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        // Fallbacks: fonts usually arrive as a .zip archive or
        // with a mangled extension (WeChat / browser downloads),
        // and such files are greyed out — unpickable — when the
        // picker only accepts font types. Accepting archives
        // and any data lets the user pick the file, and the
        // verdict moves into the in-app validate / importFont
        // chain, which answers with a visible message (for an
        // archive: unzip first, then pick the font inside).
        if let zipType = UTType(filenameExtension: "zip"), !types.contains(zipType) {
            types.append(zipType)
        }
        if !types.contains(.data) { types.append(.data) }
        return types
    }

    private func refreshAvailability() {
        runner.run({ FontInstaller.availableFamilyNames() }) { availableFamilies = $0 }
    }

    private func showPreview(_ record: FontInstallRecord) {
        if let current = previewRecord, current.id != record.id {
            FontInstaller.unregisterPreview(FontInstaller.fileURL(for: current))
        }
        previewRecordID = record.id
        previewOutcome = FontInstaller.registerForPreview(FontInstaller.fileURL(for: record))
    }

    private func attemptInstall(_ record: FontInstallRecord) {
        let url = FontInstaller.fileURL(for: record)
        runner.run({ FontInstaller.attemptPersistentInstall(url) }) { outcome in
            update(record.id) {
                $0.persistentInstalled = outcome.installed
                $0.lastAttemptMessage = outcome.message
            }
            runner.status = outcome.message
            refreshAvailability()
        }
    }

    private func attemptUninstall(_ record: FontInstallRecord) {
        let url = FontInstaller.fileURL(for: record)
        runner.run({ FontInstaller.attemptPersistentUninstall(url) }) { outcome in
            if outcome.removed {
                update(record.id) {
                    $0.persistentInstalled = false
                    $0.lastAttemptMessage = outcome.message
                }
            }
            runner.status = outcome.message
            refreshAvailability()
        }
    }

    private func update(_ id: UUID, _ mutate: (inout FontInstallRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        mutate(&records[index])
        FontInstaller.saveRecords(records)
    }
}
