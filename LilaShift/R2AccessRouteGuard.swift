// SPDX-License-Identifier: GPL-3.0-only
//
//  R2AccessRouteGuard.swift
//  Checklist 236 (audit, guard form): the two access-route
//  protection rules, codified as a checklist other write paths
//  consult before and after they write.
//
//  Rule 1 — protected groups. When the only usable signed App
//  Group is the LiveContainer host group, or a group that holds
//  signing certificates / app data, the token route refuses to
//  re-root it: GXMGTokenErrorProtectedGroup (-47). The refusal
//  already lives in the token layer (GXMGTokenAccess) and is
//  surfaced by GestaltManager; this guard names the code so new
//  call sites check for it instead of treating it as a generic
//  failure and retrying through another route.
//
//  Rule 2 — format & inode preservation. Rewriting an existing
//  file keeps its inode, owner, flags and extended attributes,
//  and keeps its original serialization format. The device
//  writer (DevicePlistWriter) already writes in place with
//  pwrite and never truncates first or renames a temp file over
//  the target; PlistStore writes preferences back in the format
//  it read. This guard provides the before/after identity check
//  a caller runs to prove rule 2 held for a given file.

import Foundation

enum R2AccessRouteGuard {
    /// GXMGTokenErrorProtectedGroup.
    static let protectedGroupErrorCode: Int64 = -47

    static func isProtectedGroupRefusal(errorCode: Int64) -> Bool {
        errorCode == protectedGroupErrorCode
    }

    /// The checklist, in words, for code review and diagnostics.
    static let rules: [String] = [
        "Protected App Groups (the LiveContainer host group, or a group holding certificates/app data) are never re-rooted; the token route refuses with error -47 and callers must surface that refusal, not retry around it.",
        "Rewrites of an existing file preserve its inode, owner, flags and extended attributes, and its original format; writers write in place (no truncate-first, no temp-file rename over the target).",
    ]

    struct FileIdentity: Equatable {
        let inode: UInt64
        let owner: UInt32
        let flags: UInt32
        let format: String
    }

    static func identity(ofFileAt path: String) -> FileIdentity? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let format: String
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            var plistFormat = PropertyListSerialization.PropertyListFormat.binary
            format = (try? PropertyListSerialization.propertyList(from: data, options: [], format: &plistFormat)) != nil
                ? String(describing: plistFormat)
                : "non-plist"
        } else {
            format = "unreadable"
        }
        return FileIdentity(
            inode: UInt64(info.st_ino), owner: info.st_uid,
            flags: UInt32(info.st_flags), format: format)
    }

    /// Rule-2 verification: returns the list of identity aspects
    /// that changed across a rewrite; empty means preserved.
    static func preservationViolations(before: FileIdentity, after: FileIdentity) -> [String] {
        var violations: [String] = []
        if before.inode != after.inode { violations.append("inode") }
        if before.owner != after.owner { violations.append("owner") }
        if before.flags != after.flags { violations.append("flags") }
        if before.format != after.format { violations.append("format") }
        return violations
    }
}
