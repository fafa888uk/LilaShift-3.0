// SPDX-License-Identifier: GPL-3.0-only
// Reads a user-supplied IPA's identity for the clone flow:
// the main bundle identifier, the display name and every
// embedded component identifier, without extracting the
// archive to disk. The component enumeration mirrors the
// signing worker's own rule (every nested .app/.appex
// bundle's CFBundleIdentifier, valid ones only, de-duplicated,
// main first, capped at 12) so the plan generated here is the
// plan the engine will rebuild at sign time — a component the
// worker would see can never be missing from the preview.
import Foundation
import ZIPFoundation

struct AppClonePackageInfo: Equatable, Sendable {
    var bundleID: String
    var displayName: String?
    var version: String?
    var build: String?
    /// Main identifier first, then every embedded component
    /// identifier in archive order.
    var componentIDs: [String]
}

enum AppCloneInspectError: Error, Equatable {
    case notAnArchive
    case missingMainInfoPlist
    case unreadableMainInfoPlist
    case missingBundleID

    var userMessage: String {
        switch self {
        case .notAnArchive:
            return cloneCopy("所选文件不是可读的 IPA 包。",
                             "The chosen file is not a readable IPA archive.")
        case .missingMainInfoPlist, .unreadableMainInfoPlist:
            return cloneCopy("包里读不到主应用的 Info.plist，无法生成克隆计划。",
                             "The package's main Info.plist cannot be read, so no clone plan can be generated.")
        case .missingBundleID:
            return cloneCopy("包里没有有效的包名（CFBundleIdentifier），无法克隆。",
                             "The package has no valid bundle identifier, so it cannot be cloned.")
        }
    }
}

enum AppCloneInspector {
    static func inspect(_ fileURL: URL) throws -> AppClonePackageInfo {
        let archive: Archive
        do {
            archive = try Archive(url: fileURL, accessMode: .read)
        } catch {
            throw AppCloneInspectError.notAnArchive
        }
        guard let mainEntry = archive.first(where: { entry in
            let parts = entry.path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload"
                && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }) else {
            throw AppCloneInspectError.missingMainInfoPlist
        }
        let appPrefix = mainEntry.path.split(separator: "/")
            .dropLast().joined(separator: "/")
        guard let mainInfo = try? plist(entryData(archive, mainEntry.path))
        else {
            throw AppCloneInspectError.unreadableMainInfoPlist
        }
        guard let bundleID = mainInfo["CFBundleIdentifier"] as? String,
              SigningPolicy.validID(bundleID) else {
            throw AppCloneInspectError.missingBundleID
        }
        var componentIDs = [bundleID]
        for entry in archive {
            let path = entry.path
            guard path.hasPrefix(appPrefix + "/"),
                  path.hasSuffix("/Info.plist") else { continue }
            let bundlePath = String(path.dropLast("/Info.plist".count))
            guard bundlePath.hasSuffix(".app") || bundlePath.hasSuffix(".appex")
            else { continue }
            guard let data = try? entryData(archive, path),
                  let info = try? plist(data),
                  let identifier = info["CFBundleIdentifier"] as? String,
                  SigningPolicy.validID(identifier),
                  !componentIDs.contains(identifier) else { continue }
            componentIDs.append(identifier)
            if componentIDs.count >= 12 { break }
        }
        let displayName = (mainInfo["CFBundleDisplayName"] as? String)
            ?? (mainInfo["CFBundleName"] as? String)
        return AppClonePackageInfo(
            bundleID: bundleID,
            displayName: displayName,
            version: mainInfo["CFBundleShortVersionString"] as? String,
            build: mainInfo["CFBundleVersion"] as? String,
            componentIDs: componentIDs)
    }

    private static func plist(_ data: Data) throws -> [String: Any] {
        let object = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil)
        guard let dict = object as? [String: Any] else {
            throw AppCloneInspectError.unreadableMainInfoPlist
        }
        return dict
    }

    private static func entryData(_ archive: Archive, _ path: String) throws -> Data {
        guard let entry = archive[path], entry.type == .file else {
            throw AppCloneInspectError.missingMainInfoPlist
        }
        var data = Data()
        do {
            _ = try archive.extract(entry) { chunk in data.append(chunk) }
        } catch {
            throw AppCloneInspectError.unreadableMainInfoPlist
        }
        return data
    }
}
