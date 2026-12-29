// SPDX-License-Identifier: GPL-3.0-only
// Font installer: import a ttf/otf/ttc, parse its
// PostScript and family names with CoreText, and preview it
// after a process-scope registration. System-wide install
// goes through the route iOS itself offers every user: a
// configuration profile with a Font payload
// (com.apple.font). The profile is built on-device, served
// once over a loopback-only endpoint and downloaded in
// Safari, then reviewed and installed by the user in
// Settings; it needs no font-install entitlement and is
// removable in Settings → General → VPN & Device
// Management. The older persistent-registration attempt is
// still offered as a secondary action: it needs the
// font-install entitlement, and without it the attempt
// fails and this page says so honestly. Installed fonts are
// for apps that let you pick a font — they do not change
// the system UI font, and replacing the system font is not
// feasible on iOS 26/27. This page never writes
// Library/Fonts/Managed and never touches AddedFontCache.
import Combine
import CoreText
import Dispatch
import Foundation
import Network
import SwiftUI
import UIKit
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
    /// When a .mobileconfig carrying this font was last
    /// generated and handed to Safari. Optional so records
    /// written before the profile route existed still decode.
    /// The app cannot observe whether the user finished the
    /// Settings install; the system font list comparison on
    /// the page is the (honest) signal.
    var profileInstallRequestedAt: Date? = nil
}

/// Outcome of building a .mobileconfig from imported fonts.
struct FontProfileBuildResult: Sendable {
    var fileURL: URL
    var profileBytes: Int
    var fontBytes: Int
}

extension FontFaceInfo: Codable {}

// MARK: - CoreText helpers

enum FontInstaller {
    static let maxFontBytes = 64 * 1024 * 1024
    private static let recordsKey = "FunTools.fontInstallRecords.v1"
    static let allowedExtensions: Set<String> = ["ttf", "otf", "ttc"]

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

    /// iOS registration handler form: errors arrive through the
    /// handler, not an out-parameter. Returns (ok, error detail).
    /// The iOS form returns Void; the outcome arrives through the
    /// handler (asynchronously for persistent scope, where the
    /// system may ask the user). Wait for it off the main thread;
    /// on the main thread (process-scope preview) the handler is
    /// delivered synchronously.
    private static func register(_ url: URL, scope: CTFontManagerScope) -> (Bool, String) {
        var detail: String?
        let semaphore = DispatchSemaphore(value: 0)
        CTFontManagerRegisterFontURLs([url as CFURL] as CFArray, scope, true) { errors, done in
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
            return (false, fontText("注册结果未在时限内返回。", "Registration did not report back in time."))
        }
        return (detail.isEmpty, detail)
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

    /// Process-scope registration for in-app preview only.
    /// Returns nil on success, otherwise the failure reason.
    /// An "already registered" error still leaves the font
    /// usable for preview, so it is reported as success.
    static func registerForPreview(_ url: URL) -> String? {
        let (ok, detail) = register(url, scope: .process)
        if ok { return nil }
        if detail.localizedCaseInsensitiveContains("already") {
            return nil
        }
        return detail.isEmpty
            ? fontText("进程内注册失败（无错误详情）。", "Process-scope registration failed (no error detail).")
            : detail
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

    /// On-disk size of an imported font file (0 when missing).
    static func fileBytes(for record: FontInstallRecord) -> Int {
        let url = fileURL(for: record)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return 0
        }
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    // MARK: Profile route

    static var profilesFolder: URL {
        FunToolsPaths.documents.appendingPathComponent("FontProfiles", isDirectory: true)
    }

    private static func profileBuildFailure(_ error: FontProfileBuilder.BuildError) -> FunToolsError {
        switch error {
        case .noFonts:
            return fail("没有可打包的字体，未生成描述文件。",
                        "No fonts to package; no profile was generated.")
        case .emptyFontData:
            return fail("有字体文件为空，未生成描述文件。",
                        "A font file is empty; no profile was generated.")
        case .unrecognizedFormat:
            return fail("有字体文件不是可识别的 ttf / otf / ttc 容器，未生成描述文件。",
                        "A font file is not a recognized ttf / otf / ttc container; no profile was generated.")
        case .tooLarge(let total, let limit):
            return fail("所选字体合计 \(FunToolsPaths.bytes(Int64(total)))，超过单个描述文件上限 \(FunToolsPaths.bytes(Int64(limit)))：字体以 base64 嵌入描述文件，文件会再大约三分之一，过大可能被系统安装流程拒绝。请减少所选字体或分开生成。",
                        "The selected fonts total \(FunToolsPaths.bytes(Int64(total))), above the per-profile limit of \(FunToolsPaths.bytes(Int64(limit))): fonts are embedded as base64, so the profile grows by about a third, and oversized profiles may be refused by the Settings install flow. Select fewer fonts or build separate profiles.")
        }
    }

    /// Builds an unsigned .mobileconfig carrying the given
    /// imported fonts and saves it under
    /// Documents/FontProfiles. Throws with a concrete reason
    /// when a file is missing, malformed or over the limit.
    static func buildProfile(for records: [FontInstallRecord]) throws -> FontProfileBuildResult {
        guard !records.isEmpty else {
            throw profileBuildFailure(.noFonts)
        }
        var inputs: [FontProfileBuilder.FontInput] = []
        var fontBytes = 0
        for record in records {
            let url = fileURL(for: record)
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                throw fail("读取已导入字体失败：\(record.fileName) 不存在或为空，未生成描述文件。",
                           "Could not read the imported font: \(record.fileName) is missing or empty; no profile was generated.")
            }
            fontBytes += data.count
            inputs.append(FontProfileBuilder.FontInput(
                familyName: record.faces.first?.familyName ?? record.fileName,
                data: data))
        }
        let names = records.map { $0.faces.first?.familyName ?? $0.fileName }
        let displayName = fontText("紫序字体：\(names.joined(separator: "、"))",
                                   "LilaShift Fonts: \(names.joined(separator: ", "))")
        let seed = UUID().uuidString.lowercased()
        let profileData: Data
        do {
            profileData = try FontProfileBuilder.makeProfile(
                fonts: inputs, displayName: displayName, seed: seed)
        } catch let error as FontProfileBuilder.BuildError {
            throw profileBuildFailure(error)
        }
        try FunToolsPaths.ensure(profilesFolder)
        let fileName = "LilaShiftFonts-\(seed.prefix(8)).mobileconfig"
        let target = profilesFolder.appendingPathComponent(fileName)
        try profileData.write(to: target, options: .atomic)
        return FontProfileBuildResult(fileURL: target,
                                      profileBytes: profileData.count,
                                      fontBytes: fontBytes)
    }
}

// MARK: - Configuration profile (Font payload)

/// Pure builder for the .mobileconfig that carries fonts.
/// The Font payload (com.apple.font) embeds each font file
/// as a <data> blob; the surrounding Configuration profile
/// is what Settings reviews and installs. The profile is
/// deliberately unsigned: the user installs it themselves
/// in Settings, and a self-signed profile would only add a
/// warning screen.
enum FontProfileBuilder {
    /// Total raw font bytes a single profile may carry.
    /// Base64 embedding inflates the profile by about a
    /// third, and oversized profiles may be refused by the
    /// Settings install flow, so one profile is capped.
    static let maxProfileFontBytes = 32 * 1024 * 1024
    static let identifierRoot = "uk.fafa888.lilashift.fonts"

    struct FontInput: Sendable {
        var familyName: String
        var data: Data
    }

    enum BuildError: Error, Equatable {
        case noFonts
        case emptyFontData
        case unrecognizedFormat
        case tooLarge(totalBytes: Int, limitBytes: Int)
    }

    /// Font container format from the magic bytes, or nil
    /// when the data is not a ttf / otf / ttc container.
    static func fontFormat(of data: Data) -> String? {
        guard data.count >= 4 else { return nil }
        let magic = [UInt8](data.prefix(4))
        if magic == [0x00, 0x01, 0x00, 0x00] || magic == [UInt8]("true".utf8) { return "ttf" }
        if magic == [UInt8]("OTTO".utf8) { return "otf" }
        if magic == [UInt8]("ttcf".utf8) { return "ttc" }
        return nil
    }

    static func validate(_ fonts: [FontInput]) throws {
        guard !fonts.isEmpty else { throw BuildError.noFonts }
        var total = 0
        for font in fonts {
            guard !font.data.isEmpty else { throw BuildError.emptyFontData }
            guard fontFormat(of: font.data) != nil else { throw BuildError.unrecognizedFormat }
            total += font.data.count
        }
        guard total <= maxProfileFontBytes else {
            throw BuildError.tooLarge(totalBytes: total, limitBytes: maxProfileFontBytes)
        }
    }

    static func makeProfile(fonts: [FontInput], displayName: String, seed: String) throws -> Data {
        try validate(fonts)
        let rootIdentifier = "\(identifierRoot).\(seed)"
        let fontPayload: [String: Any] = [
            "PayloadType": "com.apple.font",
            "PayloadVersion": 1,
            "PayloadIdentifier": "\(rootIdentifier).font",
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": "Fonts",
            "Font": fonts.map { $0.data },
        ]
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": rootIdentifier,
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": displayName,
            "PayloadDescription": "Installs the listed font(s) system-wide for apps that offer font picking. Removable in Settings → General → VPN & Device Management. 由紫序生成：把所列字体系统级安装，供支持选字体的 App 使用；在 设置 → 通用 → VPN 与设备管理 中可移除。",
            "PayloadOrganization": "LilaShift",
            "PayloadContent": [fontPayload],
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: profile, format: .xml, options: 0)
    }
}

/// One-purpose loopback HTTP server that hands the generated
/// .mobileconfig to Safari. Bound to the loopback interface
/// only, gated by a random path token, alive for a fixed
/// lifetime; a background task keeps the process runnable
/// while the user switches to Safari and confirms the
/// download. Safari's own download flow then stages the
/// profile in Settings — the app never pretends the install
/// finished inside the app.
final class FontProfileInstallServer: @unchecked Sendable {
    private let payload: Data
    private let fileName: String
    private let pathToken: String
    private let lifetime: TimeInterval
    private let queue = DispatchQueue(label: "uk.fafa888.lilashift.font-profile-server")
    private var listener: NWListener?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var stopped = false

    init(payload: Data, fileName: String, lifetime: TimeInterval = 120) {
        self.payload = payload
        self.fileName = fileName
        self.pathToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        self.lifetime = lifetime
    }

    /// Starts listening; the completion receives the Safari
    /// URL, or nil when the listener failed to start.
    func start(completion: @escaping (URL?) -> Void) {
        queue.async {
            do {
                let parameters = NWParameters.tcp
                parameters.requiredInterfaceType = .loopback
                let listener = try NWListener(using: parameters, on: .any)
                self.listener = listener
                listener.newConnectionHandler = { [weak self] connection in
                    self?.serve(connection)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        if let port = listener.port?.rawValue {
                            completion(URL(string: "http://127.0.0.1:\(port)/\(self.pathToken)/\(self.fileName)"))
                        } else {
                            completion(nil)
                        }
                    case .failed, .cancelled:
                        completion(nil)
                    default:
                        break
                    }
                }
                listener.start(queue: self.queue)
                self.beginBackgroundTask()
                self.queue.asyncAfter(deadline: .now() + self.lifetime) { [weak self] in
                    self?.stop()
                }
            } catch {
                completion(nil)
            }
        }
    }

    func stop() {
        queue.async {
            guard !self.stopped else { return }
            self.stopped = true
            self.listener?.cancel()
            self.listener = nil
            if self.backgroundTask != .invalid {
                let task = self.backgroundTask
                self.backgroundTask = .invalid
                DispatchQueue.main.async {
                    UIApplication.shared.endBackgroundTask(task)
                }
            }
        }
    }

    private func beginBackgroundTask() {
        DispatchQueue.main.async {
            self.backgroundTask = UIApplication.shared.beginBackgroundTask(
                withName: "FontProfileInstall") { [weak self] in
                self?.stop()
            }
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let request = data.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
            let head: String
            let body: Data
            if request.hasPrefix("GET /\(self.pathToken)/") {
                head = "HTTP/1.1 200 OK\r\n"
                    + "Content-Type: application/x-apple-aspen-config\r\n"
                    + "Content-Disposition: attachment; filename=\"\(self.fileName)\"\r\n"
                    + "Content-Length: \(self.payload.count)\r\n"
                    + "Connection: close\r\n\r\n"
                body = self.payload
            } else {
                head = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                body = Data()
            }
            connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in
                if body.isEmpty {
                    connection.cancel()
                } else {
                    connection.send(content: body, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            })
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
    @State private var previewError: String?
    @State private var pendingDelete: FontInstallRecord?
    @State private var profileSelection: Set<UUID> = []
    @State private var generatedProfile: URL?
    @State private var profileServer: FontProfileInstallServer?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var previewRecord: FontInstallRecord? {
        records.first { $0.id == previewRecordID }
    }

    var body: some View {
        List {
            Section {
                Text(fontText("导入 ttf / otf / ttc 字体：解析 PostScript 名与家族名、在本页预览。系统级安装走描述文件路线：把字体打包成带 Font payload 的配置描述文件，经 Safari 下载后在设置里由你确认安装，装后系统级可用（供支持选字体的 App 使用），不需要字体安装 entitlement。描述文件装的字体在 设置 → 通用 → VPN 与设备管理 里可见、可删。另保留「尝试直接注册」（persistent）：它需要字体安装 entitlement，当前签名若不具备会如实报告失败。本页不改变系统界面字体；系统字体替换在 iOS 26/27 不可行，本页不做、也不宣传。",
                              "Import a ttf / otf / ttc font: parse its PostScript and family names and preview it here. System-wide install uses the profile route: the font is packaged into a configuration profile with a Font payload, downloaded in Safari and confirmed by you in Settings; once installed it is available system-wide to apps that offer font picking, and no font-install entitlement is needed. Profile-installed fonts are visible and removable in Settings → General → VPN & Device Management. A secondary \"try direct registration\" (persistent) remains: it needs the font-install entitlement, and if the current signature lacks it, the failure is reported as-is. This page does not change the system UI font; replacing the system font is not feasible on iOS 26/27 and is neither done nor claimed here."))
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
                if runner.busy { ProgressView() }
            }

            Section(fontText("描述文件安装（系统级，推荐）", "Profile install (system-wide, recommended)")) {
                Text(fontText("勾选要装的字体（可多选，打包进同一个描述文件），点下方按钮：紫序在本机生成描述文件并切换到 Safari 下载，之后请到设置里完成安装。装好后回本页刷新系统字体列表，家族出现即代表系统已能看到该字体。",
                              "Tick the fonts to install (several can be bundled into one profile) and tap the button: LilaShift builds the profile on-device and switches to Safari to download it; finish the install in Settings. Afterwards return here and refresh the system font comparison — the family appearing means the system can see the font."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if records.isEmpty {
                    Text(fontText("先在上方导入至少一个字体。",
                                  "Import at least one font above first."))
                        .foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    Toggle(isOn: selectionBinding(for: record.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.faces.first?.familyName ?? record.fileName)
                            Text(FunToolsPaths.bytes(Int64(FontInstaller.fileBytes(for: record))))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !profileSelection.isEmpty {
                    Text(fontText("已选 \(selectedRecords.count) 个字体，合计 \(FunToolsPaths.bytes(Int64(selectedFontBytes)))（上限 \(FunToolsPaths.bytes(Int64(FontProfileBuilder.maxProfileFontBytes)))，超限会明确提示、不生成）。",
                                  "\(selectedRecords.count) font(s) selected, \(FunToolsPaths.bytes(Int64(selectedFontBytes))) total (limit \(FunToolsPaths.bytes(Int64(FontProfileBuilder.maxProfileFontBytes))); over the limit nothing is generated and the reason is stated."))
                        .font(.caption)
                        .foregroundStyle(selectedFontBytes > FontProfileBuilder.maxProfileFontBytes ? Color.orange : Color.secondary)
                }
                Button { installSelectedViaProfile() } label: {
                    Label(fontText("生成描述文件并去 Safari 下载安装", "Build profile & download in Safari"),
                          systemImage: "doc.badge.gearshape")
                }
                .disabled(runner.busy || profileSelection.isEmpty)
                if let generatedProfile {
                    ShareLink(item: generatedProfile) {
                        Label(fontText("分享 / 保存已生成的描述文件", "Share / save the generated profile"),
                              systemImage: "square.and.arrow.up")
                    }
                    Text(fontText("也可以把描述文件保存到「文件」App，再在「文件」里打开它，按系统提示去设置中完成安装。",
                                  "You can also save the profile to the Files app, open it there, and follow the system prompt to finish installing it in Settings."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(fontText("安装步数（离开紫序后）：① Safari 弹窗点「允许」下载；② 打开「设置」，点顶部的「已下载描述文件」；③ 点「安装」、输入锁屏密码、再点「安装」确认；④ 回到本页点「刷新系统字体列表对照」确认。",
                              "Steps (after leaving LilaShift): 1) In Safari, tap Allow to download; 2) Open Settings and tap \"Profile Downloaded\" at the top; 3) Tap Install, enter your passcode, and confirm Install; 4) Return here and refresh the system font comparison to confirm."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let record = previewRecord {
                Section(fontText("预览", "Preview")) {
                    if let previewError {
                        Text(fontText("预览注册失败：\(previewError)。下方可能回退为系统字体渲染。",
                                      "Preview registration failed: \(previewError). Text below may fall back to a system font."))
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
                        Text(fontText("\(record.importedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.persistentInstalled ? "已直接注册" : "未直接注册") · 系统字体列表中\(record.faces.contains { availableFamilies.contains($0.familyName) } ? "可见该家族" : "未见该家族")",
                                      "\(record.importedAt.formatted(date: .abbreviated, time: .shortened)) · \(record.persistentInstalled ? "directly registered" : "not directly registered") · family \(record.faces.contains { availableFamilies.contains($0.familyName) } ? "visible" : "not visible") in the system font list"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let requestedAt = record.profileInstallRequestedAt {
                            Text(fontText("已于 \(requestedAt.formatted(date: .abbreviated, time: .shortened)) 生成描述文件：是否装好以系统字体列表为准（上方家族可见＝已装；不可见＝还没在设置里完成安装）。删除走 设置 → 通用 → VPN 与设备管理。",
                                          "Profile generated on \(requestedAt.formatted(date: .abbreviated, time: .shortened)): whether it is installed is told by the system font list above (family visible = installed; not visible = the Settings install is not finished yet). Remove it in Settings → General → VPN & Device Management."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !record.lastAttemptMessage.isEmpty {
                            Text(record.lastAttemptMessage)
                                .font(.caption)
                                .foregroundStyle(record.persistentInstalled ? Color.secondary : Color.orange)
                        }
                        HStack(spacing: 16) {
                            Button(fontText("预览", "Preview")) { showPreview(record) }
                            Button(fontText("描述文件安装", "Install via profile")) {
                                installViaProfile([record])
                            }
                            if !record.persistentInstalled {
                                Button(fontText("尝试直接注册", "Try direct registration")) {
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
                Text(fontText("按安装方式分开删：描述文件装的字体，到 设置 → 通用 → VPN 与设备管理，点开「紫序字体：…」描述文件 →「移除描述文件」，字体随描述文件一起移除；直接注册装的字体，到 设置 → 通用 → 字体 中移除（点进字体后删除/移除）。上方「删除本地副本」只删紫序文档里的字体文件与本页记录，不会卸载任何一种系统级安装；「尝试注销」失败时同样走系统设置移除。",
                              "Removal depends on how the font was installed: profile-installed fonts go away with their profile — Settings → General → VPN & Device Management, open the \"LilaShift Fonts: …\" profile and tap Remove Profile. Directly registered fonts are removed in Settings → General → Fonts (open the font, then delete/remove). \"Delete local copy\" above only removes the font file in LilaShift's Documents and this page's record — it uninstalls neither kind of system-wide install; if \"Try unregister\" fails, use Settings as well."))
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
        .onDisappear {
            profileServer?.stop()
            profileServer = nil
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning from Settings after a profile install:
            // refresh the system font list so the page can show
            // whether the family is now visible system-wide.
            if phase == .active { refreshAvailability() }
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
                        profileSelection.remove(id)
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
        previewError = FontInstaller.registerForPreview(FontInstaller.fileURL(for: record))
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

    // MARK: Profile route (view helpers)

    private var selectedRecords: [FontInstallRecord] {
        records.filter { profileSelection.contains($0.id) }
    }

    private var selectedFontBytes: Int {
        selectedRecords.reduce(0) { $0 + FontInstaller.fileBytes(for: $1) }
    }

    private func selectionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { profileSelection.contains(id) },
            set: { isOn in
                if isOn { profileSelection.insert(id) } else { profileSelection.remove(id) }
            })
    }

    private func installSelectedViaProfile() {
        installViaProfile(selectedRecords)
    }

    /// Builds the profile for the given fonts, remembers that
    /// the hand-off happened, then serves the file to Safari.
    /// The status copy is explicit that the install itself is
    /// finished by the user in Settings — never claimed here.
    private func installViaProfile(_ chosen: [FontInstallRecord]) {
        guard !chosen.isEmpty else { return }
        runner.run({ try FontInstaller.buildProfile(for: chosen) }) { result in
            generatedProfile = result.fileURL
            for record in chosen {
                update(record.id) { $0.profileInstallRequestedAt = Date() }
            }
            runner.status = fontText("描述文件已生成（\(FunToolsPaths.bytes(Int64(result.profileBytes)))），正在打开 Safari 下载。请按上方步数到设置中完成安装；装好后回本页刷新系统字体列表确认。",
                                     "Profile generated (\(FunToolsPaths.bytes(Int64(result.profileBytes)))). Opening Safari to download it — finish the install in Settings using the steps above, then return here and refresh the system font comparison.")
            startProfileServer(fileURL: result.fileURL)
        }
    }

    private func startProfileServer(fileURL: URL) {
        guard let data = try? Data(contentsOf: fileURL) else {
            runner.status = fontText("读取刚生成的描述文件失败，可用「分享 / 保存已生成的描述文件」改走「文件」App 安装。",
                                     "Could not read back the generated profile. Use \"Share / save the generated profile\" above and install it from the Files app instead.")
            return
        }
        profileServer?.stop()
        let server = FontProfileInstallServer(payload: data, fileName: fileURL.lastPathComponent)
        profileServer = server
        server.start { url in
            DispatchQueue.main.async {
                guard let url else {
                    runner.status = fontText("本机下载服务启动失败，描述文件已保存，可用「分享 / 保存已生成的描述文件」改走「文件」App 安装。",
                                             "The local download server failed to start. The profile is saved — use \"Share / save the generated profile\" above and install it from the Files app instead.")
                    return
                }
                openURL(url)
            }
        }
    }
}
