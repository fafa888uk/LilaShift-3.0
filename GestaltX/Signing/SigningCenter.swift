// SPDX-License-Identifier: GPL-3.0-only
import BackgroundTasks
import Combine
import Foundation
import SigningEngine
import UserNotifications

func signCopy(_ zh: String, _ en: String) -> String { LilaCopy.localized(zh, en) }

func signingDescription(_ error: Error) -> String {
    switch error {
    case let issue as SigningFailure:
        switch issue {
        case .invalidIdentity: return signCopy("证书已过期，或密码与证书不匹配。", "Certificate expired or incorrect password.")
        case .untrustedProfile: return signCopy("描述文件未通过签名或设备授权检查。", "Profile signature or device authorization check failed.")
        case .profileMismatch: return signCopy("请核对证书、团队及每个 App 和扩展的标识符。", "Check the certificate, team and each app and extension identifier.")
        case .missingCapability: return signCopy("描述文件缺少应用组或网络扩展权限。", "Missing app group or network extension entitlement.")
        case .noExtension, .expired: return signCopy("新证书和描述文件未延长有效期。", "The new identity and profiles do not extend validity.")
        default: return issue.rawValue
        }
    case let issue as SigningLocalError:
        switch issue {
        case .notificationPermission: return signCopy("请在系统设置中允许紫序发送通知。", "Allow LilaShift notifications in Settings.")
        case .importLimit: return signCopy("文件为空或超出导入限制。", "File is empty or exceeds the import limit.")
        case .useRenewal: return signCopy("请使用上方的续签功能更新紫序。", "Use renewal to update LilaShift.")
        case .invalidArchive: return signCopy("无法检查安装包，或包含受保护的可执行文件。", "Invalid package or protected executable.")
        case .missingAccountOrProfiles: return signCopy("需要有效期更长的主程序及两个扩展描述文件，或配置开发者团队。", "Provide newer profiles for the app and both extensions or configure a developer team.")
        case .installUnverified: return signCopy("未确认实际安装结果。", "Installation could not be verified.")
        case .renewalPending: return signCopy("上次续签仍在等待验证。", "The last renewal still needs verification.")
        case .reminderMissing: return signCopy("未能确认到期提醒。", "Could not confirm the scheduled reminder.")
        case .wrongTeam: return signCopy("应用标识或开发团队与当前安装不符。", "The app or team differs from this installation.")
        case .storage: return signCopy("无法保存签名资料。", "Could not save the signing material.")
        case .keychain(let status): return "Keychain (\(status))"
        }
    case let issue as ProvisioningError:
        if case let .apple(status, code) = issue { return "Apple Developer · HTTP \(status) · \(code)" }
        return "Apple Developer · \(issue)"
    case let issue as DVTError: return L(issue.messageKey)
    case let issue as DVTInstallError:
        if case let .transport(stage, underlying) = issue { return stage.rawValue + " · " + L(underlying.messageKey) }
        return "Install · \(issue)"
    default:
        let ns = error as NSError
        return "\(ns.domain) (\(ns.code))"
    }
}

private final class SigningNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SigningNotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix("aurora.signing.") || notification.request.identifier.hasPrefix("aurora.sideload.") || notification.request.identifier == "aurora.audio.check" { handler([.banner, .list, .sound]) }
        else { handler([]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if request.identifier.hasPrefix("aurora.sideload."),
           let id = request.content.userInfo["trackedID"] as? String,
           let version = request.content.userInfo["version"] as? String {
            Task { @MainActor in await SideloadCenter.shared.follow(id: id, version: version) }
        } else if request.identifier.hasPrefix("aurora.signing.") {
            Task { @MainActor in SideloadCenter.shared.showSigning = true }
        }
    }
}

@MainActor
final class SigningCenter: ObservableObject {
    static let shared = SigningCenter()
    static let taskID = "com.fafa.lilashift.aurora.signing.refresh"
    private static let reminderID = "aurora.signing.expiry"
    private static let autoKey = "aurora.signing.auto"
    private static let alertKey = "aurora.signing.notifications"
    private static let retryKey = "aurora.signing.retry"
    private static let lastKey = "aurora.signing.lastResult"
    private let worker = SigningWorker()
    private var checking = false
    private let defaults = UserDefaults.standard
    private let notifications = UNUserNotificationCenter.current()

    @Published private(set) var overview = SigningOverview()
    @Published private(set) var busy = false
    @Published private(set) var message = UserDefaults.standard.string(forKey: SigningCenter.lastKey) ?? ""
    @Published private(set) var automatic = UserDefaults.standard.bool(forKey: autoKey)
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: alertKey)
    @Published private(set) var deliveryWarning = ""

    static func register() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = SigningNotificationDelegate.shared }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            let work = Task { @MainActor in await shared.checkDue() }
            task.expirationHandler = { work.cancel() }
            Task {
                let ok = await work.value
                task.setTaskCompleted(success: ok && !work.isCancelled)
            }
        }
    }

    func readOverview() async {
        do { overview = try await worker.overview() }
        catch { message = signingDescription(error) }
    }

    private func record(_ value: String) {
        message = value
        defaults.set(value, forKey: Self.lastKey)
    }

    private func permission(prompt: Bool) async throws {
        let settings = await notifications.notificationSettings()
        if settings.authorizationStatus == .notDetermined && prompt {
            if try await notifications.requestAuthorization(options: [.alert, .sound]) { return }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            throw SigningLocalError.notificationPermission
        }
    }

    private func enqueue(_ text: String, id: String, date: Date? = nil) async throws {
        try await permission(prompt: false)
        let content = UNMutableNotificationContent()
        content.title = GestaltBrand.productTitle
        content.body = text
        content.sound = NotificationAudio.current
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        try await notifications.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func syncReminder() async throws {
        guard let expiry = overview.installed?.expiry,
              let date = SigningPolicy.futureReminder(expiry: expiry, now: Date()) else { throw SigningFailure.expired }
        let id = Self.reminderID
        let text = signCopy("紫序的描述文件即将到期，请检查续签结果。", "LilaShift’s profile expires soon. Check renewal.") + " " + expiry.formatted()
        let pending = await notifications.pendingNotificationRequests()
        if pending.contains(where: { $0.identifier == id && $0.content.body == text }) { return }
        let marker = "aurora.signing.reminded"
        if date.timeIntervalSinceNow <= 2, defaults.object(forKey: marker) as? Date == expiry { return }
        try await enqueue(text, id: id, date: date)
        if date.timeIntervalSinceNow > 5 {
            guard await notifications.pendingNotificationRequests().contains(where: { $0.identifier == id }) else {
                throw SigningLocalError.reminderMissing
            }
        }
        defaults.set(expiry, forKey: marker)
    }

    private func notifyResult(_ text: String) async {
        record(text)
        do {
            try await enqueue(text, id: "aurora.signing." + UUID().uuidString)
            deliveryWarning = ""
        } catch { deliveryWarning = signingDescription(error) }
    }

    func setAlerts(_ enabled: Bool) async {
        do {
            if enabled {
                try await permission(prompt: true)
                try await syncReminder()
            } else {
                disableAuto()
                notifications.removePendingNotificationRequests(withIdentifiers: [Self.reminderID])
                defaults.removeObject(forKey: "aurora.signing.reminded")
            }
            alerts = enabled
            defaults.set(enabled, forKey: Self.alertKey)
            deliveryWarning = ""
        } catch { deliveryWarning = signingDescription(error) }
    }

    private func schedule() throws {
        guard let expiry = overview.installed?.expiry else { throw SigningFailure.untrustedProfile }
        let request = BGProcessingTaskRequest(identifier: Self.taskID)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity = overview.hasTeam
        let next = defaults.object(forKey: Self.retryKey) as? Date ?? Date()
        request.earliestBeginDate = max(next, expiry.addingTimeInterval(-2 * 86400), Date().addingTimeInterval(900))
        try BGTaskScheduler.shared.submit(request)
    }

    private func disableAuto() {
        automatic = false
        defaults.set(false, forKey: Self.autoKey)
        defaults.removeObject(forKey: Self.retryKey)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
    }

    func setAutomatic(_ enabled: Bool) async {
        guard enabled else { disableAuto(); return }
        await setAlerts(true)
        guard alerts, deliveryWarning.isEmpty else { return }
        do {
            guard overview.certificateExpiry != nil else { throw SigningFailure.invalidIdentity }
            try schedule()
            automatic = true
            defaults.set(true, forKey: Self.autoKey)
            _ = await checkDue()
        } catch { disableAuto(); record(signingDescription(error)) }
    }

    @discardableResult
    func checkDue() async -> Bool {
        guard !busy, !checking else { return false }
        checking = true
        defer { checking = false }
        let pending = await worker.pending()
        guard automatic || alerts || pending != nil else { return true }
        await readOverview()
        if let pending {
            do {
                if try await worker.confirm(pending) {
                    try await worker.clearPending()
                    defaults.removeObject(forKey: Self.retryKey)
                    await notifyResult(signCopy("紫序续签成功，有效期已更新至 ", "Renewal verified through ") + pending.expected.expiry.formatted())
                } else if Date().timeIntervalSince(pending.requested) > 600 {
                    try await worker.clearPending()
                    await notifyResult(signCopy("续签失败，已安装的描述文件没有更新。", "Renewal failed. Installed profiles did not change."))
                } else {
                    if automatic { try schedule() }
                    return false
                }
            } catch {
                record(signingDescription(error))
                if automatic { try? schedule() }
                return false
            }
        }
        if alerts {
            do { try await permission(prompt: false); try await syncReminder(); deliveryWarning = "" }
            catch { deliveryWarning = signingDescription(error) }
        }
        guard automatic else { return true }
        do { try schedule() } catch { deliveryWarning = signingDescription(error) }
        guard let expiry = overview.installed?.expiry else { return false }
        let retry = defaults.object(forKey: Self.retryKey) as? Date ?? .distantPast
        guard retry <= Date(), expiry.timeIntervalSinceNow <= 2 * 86400 else { return true }
        return await install(renewSelf: true, scheduled: true)
    }

    func save(archive: Data, password: String, profiles: [Data], team: DeveloperTeam?) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await worker.configure(archive: archive, password: password, profiles: profiles, team: team)
            disableAuto()
            await readOverview()
            record(signCopy("签名资料已加密保存在本机。", "Signing material saved encrypted on this device."))
            return true
        } catch { record(signingDescription(error)); return false }
    }

    @discardableResult
    func importIPA(_ url: URL) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await worker.importIPA(url)
            record(signCopy("请核对应用标识和版本后再安装。", "Check the identifier and version before installing."))
        } catch { record(signingDescription(error)); return false }
        await readOverview()
        return true
    }

    @discardableResult
    func install(renewSelf: Bool, scheduled: Bool = false) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        if renewSelf && !scheduled { await setAlerts(true) }
        message = signCopy("正在检查签名资料…", "Checking identity…")
        if renewSelf { defaults.set(Date().addingTimeInterval(4 * 3600), forKey: Self.retryKey) }
        do {
            let receipt = try await worker.signAndInstall(renewSelf: renewSelf) { [weak self] stage in
                Task { @MainActor [weak self] in
                    if let self, self.busy { self.message = stage }
                }
            }
            if renewSelf {
                record(signCopy("已提交安装，重新打开紫序后核对有效期。", "Install submitted. Reopen LilaShift to verify expiry."))
            } else {
                record(signCopy("设备已回读安装版本 ", "Device reports installed version ") + receipt.version + " (\(receipt.build))")
                await readOverview()
            }
            return true
        } catch {
            let detail = signingDescription(error)
            if renewSelf {
                await notifyResult(signCopy("紫序续签失败 · ", "Renewal failed · ") + detail)
                if automatic { try? schedule() }
            } else { record(detail) }
            return false
        }
    }

    func forget() async {
        guard !busy else { return }
        await setAlerts(false)
        do {
            try await worker.forget()
            record("")
            await readOverview()
        } catch { record(signingDescription(error)) }
    }
}
