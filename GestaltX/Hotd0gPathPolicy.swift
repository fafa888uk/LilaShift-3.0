// SPDX-License-Identifier: GPL-3.0-only
//
//  Hotd0gPathPolicy.swift
//  Pure path policy for hotd0g file grants: which route may
//  serve which target path. Policy shape follows the route
//  plan settled by QuinnTangO/3106 v3.2.14 (GPL-3.0; see
//  THIRD_PARTY_NOTICES), itself aligned with Erosion-CN
//  v1.0.19 — reimplemented here as a Foundation-only,
//  unit-testable classifier for LilaShift's grant entries.
//
//  The discipline this encodes is the 27.3 lesson: routes
//  are not interchangeable. Library paths go ONLY through
//  the local-carrier (local-swap) route — sending a Library
//  path through the Photos FileProvider traversal poisons
//  the shared XPC connection and makes later local-swap
//  grants fast-fail. Containers and Media go only through
//  Photos traversal. Other mobile paths try local-swap,
//  then a direct bookmark, then a LocalStorage fid.
//  MobileGestalt's own directory is never a file-grant
//  target here: the cache has its own token route and this
//  policy must not offer it a second, weaker one.

import Foundation

enum Hotd0gPathPolicy {
    enum Route: String, CaseIterable, Sendable {
        case localSwap = "local-swap"
        case photos = "photos"
        case bookmark = "bookmark"
        case fid = "fid"
    }

    enum RootCategory: String, Sendable {
        case containers
        case media
        case library
        case mobileOther
        case outside
    }

    static let containersRoot = "/private/var/mobile/Containers"
    static let mediaRoot = "/private/var/mobile/Media"
    static let libraryRoot = "/private/var/mobile/Library"
    static let mobileRoot = "/private/var/mobile"
    static let mobileGestaltRoot = "/private/var/mobile/Library/MobileGestalt"

    /// Lexical canonicalization: maps `/var` to `/private/var`,
    /// folds `.` and `..` BEFORE any root check (so escapes are
    /// judged on the folded result), strips trailing slashes.
    static func canonicalPrivatePath(_ raw: String) -> String {
        guard !raw.isEmpty, !raw.contains("\0") else { return "" }
        var path = raw
        if path == "/var" {
            path = "/private/var"
        } else if path.hasPrefix("/var/") {
            path = "/private" + path
        }
        var parts: [String] = []
        for piece in path.split(separator: "/", omittingEmptySubsequences: true) {
            let component = String(piece)
            if component == "." { continue }
            if component == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(component)
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Component-boundary containment, checked after
    /// canonicalization (`Containers2` never matches
    /// `Containers`).
    static func isUnderRoot(_ raw: String, root: String) -> Bool {
        let path = canonicalPrivatePath(raw)
        let rootPath = canonicalPrivatePath(root)
        if path.isEmpty || rootPath.isEmpty { return false }
        if path == rootPath { return true }
        return path.hasPrefix(rootPath + "/")
    }

    static func rootCategory(for raw: String) -> RootCategory {
        if isUnderRoot(raw, root: containersRoot) { return .containers }
        if isUnderRoot(raw, root: mediaRoot) { return .media }
        if isUnderRoot(raw, root: libraryRoot) { return .library }
        if isUnderRoot(raw, root: mobileRoot) { return .mobileOther }
        return .outside
    }

    /// Whether the local-carrier route may serve this path at
    /// all: any non-root path under /private/var/mobile except
    /// MobileGestalt's own directory.
    static func isLocalSwapEligible(_ raw: String) -> Bool {
        let path = canonicalPrivatePath(raw)
        guard path != mobileRoot, isUnderRoot(path, root: mobileRoot) else { return false }
        return !isUnderRoot(path, root: mobileGestaltRoot)
    }

    /// The deterministic route order for a target path.
    /// Empty for paths no file grant may serve.
    static func routePlan(for raw: String) -> [Route] {
        switch rootCategory(for: raw) {
        case .library:
            return isLocalSwapEligible(raw) ? [.localSwap] : []
        case .containers, .media:
            return [.photos]
        case .mobileOther:
            return [.localSwap, .bookmark, .fid]
        case .outside:
            return []
        }
    }
}
