// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct MobileGestaltAccess: Equatable, Sendable {
    static let group = "systemgroup.com.apple.mobilegestaltcache"
    static let cachePath = "Library/Caches/com.apple.MobileGestalt.plist"

    enum Authorization: Equatable, Sendable {
        case unchecked, uncheckedBySystem, noGroups, missingSystemGroup, containerUnavailable, authorized

        var detailKey: String {
            switch self {
            case .unchecked: "Authority Not Checked"
            case .uncheckedBySystem: "iOS did not report effective App Group permissions."
            case .noGroups: "This installation has no effective App Groups."
            case .missingSystemGroup: "The MobileGestalt system group is absent from this installation's effective permissions."
            case .containerUnavailable: "iOS did not open the authorized MobileGestalt system container."
            case .authorized: "iOS opened the authorized MobileGestalt system container."
            }
        }
    }

    enum Cache: Equatable, Sendable {
        case unchecked, missing, invalidPath, unreadable, readable

        var issueKey: String? {
            switch self {
            case .unchecked, .readable: nil
            case .missing: "The MobileGestalt cache file is missing."
            case .invalidPath: "The MobileGestalt cache path or file type could not be verified."
            case .unreadable: "iOS denied access to the MobileGestalt cache file."
            }
        }
    }

    let authorization: Authorization
    let cache: Cache
    let canWrite: Bool

    static let unchecked = Self(authorization: .unchecked, cache: .unchecked, canWrite: false)
    var canRead: Bool { authorization == .authorized && cache == .readable }

    var unavailableKey: String? {
        if canRead || authorization == .unchecked { return nil }
        return authorization == .authorized ? cache.issueKey : authorization.detailKey
    }

    static func inspect(groups: [String]?, container: () -> URL?, target: URL,
                        fileManager: FileManager = .default) -> Self {
        let authorization: Authorization
        if let groups {
            authorization = groups.contains(group) ? .authorized : groups.isEmpty ? .noGroups : .missingSystemGroup
        } else {
            authorization = .uncheckedBySystem
        }
        guard authorization == .authorized else {
            return Self(authorization: authorization, cache: .unchecked, canWrite: false)
        }
        guard target.isFileURL, let container = container(), container.isFileURL else {
            return Self(authorization: .containerUnavailable, cache: .unchecked, canWrite: false)
        }
        let root = container.resolvingSymlinksInPath().standardizedFileURL.path
        let expected = container.appending(path: cachePath).resolvingSymlinksInPath().standardizedFileURL.path
        let actual = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard actual.hasPrefix(root + "/"), expected == actual else {
            return Self(authorization: .authorized, cache: .invalidPath, canWrite: false)
        }
        do {
            let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            let cache: Cache = if values.isRegularFile != true || values.isSymbolicLink == true {
                .invalidPath
            } else if fileManager.isReadableFile(atPath: actual) {
                .readable
            } else {
                .unreadable
            }
            return Self(authorization: .authorized, cache: cache,
                        canWrite: cache == .readable && fileManager.isWritableFile(atPath: actual))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return Self(authorization: .authorized, cache: .missing, canWrite: false)
        } catch {
            return Self(authorization: .authorized, cache: .unreadable, canWrite: false)
        }
    }
}
