// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import UserNotifications

enum NotificationAudio {
    static let file = "LilaShift-Alert.wav"
    static var current: UNNotificationSound {
        UserDefaults.standard.bool(forKey: "aurora.audio.custom")
            ? UNNotificationSound(named: UNNotificationSoundName(rawValue: file)) : .default
    }

    static func prepare(_ source: SelectedFileVault.Document) throws -> Data {
        let suffix = source.url.pathExtension.lowercased()
        guard AppSoundDirectory.extensions.contains(suffix) else { throw SelectedFileVault.Failure.unsupportedType }
        let audio = try AppSoundCodec.namedReplacement(source.bytes, suffix: suffix, targetSuffix: "wav")
        _ = try AppSoundCodec.inspect(audio, extension: "wav")
        return audio
    }

    static func set(_ source: SelectedFileVault.Document?) throws {
        let folder = URL.libraryDirectory.appendingPathComponent("Sounds", isDirectory: true)
        let target = folder.appendingPathComponent(file)
        if let source {
            let data = try prepare(source)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            guard try Data(contentsOf: target) == data else { throw SelectedFileVault.Failure.mismatch }
        } else if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        UserDefaults.standard.set(source != nil, forKey: "aurora.audio.custom")
    }

    static func send() async throws {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else { throw SigningLocalError.notificationPermission }
        let settings = await center.notificationSettings()
        guard settings.soundSetting == .enabled else { throw SigningLocalError.notificationPermission }
        let content = UNMutableNotificationContent()
        content.title = GestaltBrand.productTitle
        content.body = LilaCopy.localized("紫序通知声音测试", "LilaShift notification sound test")
        content.sound = current
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 6, repeats: false)
        try await center.add(UNNotificationRequest(identifier: "aurora.audio.check", content: content, trigger: trigger))
    }

    static func refreshPending() async throws {
        let center = UNUserNotificationCenter.current()
        for request in await center.pendingNotificationRequests() where request.identifier == "aurora.signing.expiry" {
            guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
                  let when = (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate(), when.timeIntervalSinceNow > 2 else { continue }
            content.sound = current
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, when.timeIntervalSinceNow), repeats: false)
            try await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
        }
    }
}
