// SPDX-License-Identifier: GPL-3.0-only
//
//  CarrierLabBuilder.swift
//  "Lab mode" for the Standalone 5G tool: instead of only
//  rebinding a slot to a bundle Apple already shipped, build a
//  local carrier bundle from the slot's CURRENT bundle — copy
//  it verbatim, keep the untouched carrier.plist inside as
//  `carrier-original.plist`, inject the standalone 5G / VoNR
//  switch keys into the copy's carrier.plist, verify by
//  re-reading, and let the existing rebinding engine point the
//  slot at the result.
//
//  Why this exists (device-proven, 2026-12-25): rebinding to a
//  stock profile only surfaces the switches that profile
//  happens to carry — on the reference device a CMHK rebind
//  applied cleanly yet no standalone switch appeared, while a
//  locally built bundle with the keys present did show them.
//  The key names below are the ones that device evidence
//  supports; see projects/lilashift-550/CARRIER5G-LAB-DESIGN.md
//  for the full design, the evidence boundary and the list of
//  what is NOT yet verified (system acceptance of a locally
//  built bundle is the big one — nothing here claims it).
//
//  The builder is directory-parameterised and pure POSIX +
//  PropertyListSerialization, so the whole pipeline — parse
//  (binary and XML), inject, verify, copy, rebuild — is
//  host-testable against temporary directories, exactly like
//  the rebinding engine. Granting sandbox access to the real
//  directories is the store's job.
//

import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum CarrierLabBuilder {

    // MARK: Names

    /// Per-slot lab bundle folder name. Two slots can sit on
    /// different source bundles, so each slot gets its own lab
    /// bundle built from its own current profile.
    static func labBundleName(for slot: CarrierSlot) -> String {
        "CarrierLab\(slot.rawValue).bundle"
    }

    static let labPlistName = "carrier.plist"
    static let originalPlistName = "carrier-original.plist"

    static func isLabBundleName(_ name: String) -> Bool {
        // Exact match against the names this builder generates:
        // a prefix/suffix test also accepted foreign bundles
        // that merely look lab-made (CarrierLabFoo.bundle),
        // which the restore/lab detection then treated as ours.
        CarrierSlot.allCases.contains { name == labBundleName(for: $0) }
    }

    // MARK: Injection key set

    /// The standalone 5G / VoNR switch keys, written as plist
    /// booleans. This is the key set the first lab version
    /// injected and the one device evidence supports.
    static let injectedValues: [(key: String, value: Bool)] = [
        ("Show5GStandaloneSwitch", true),
        ("Enable5GStandaloneByDefault", true),
        ("ShowVoNRSwitch", true),
        ("EnableVoNRByDefault", true),
        ("SupportsVoNR", true),
    ]

    /// International-roaming key group (added 2026-12-26 under
    /// the full-integration directive). The key names come from
    /// the IPCCWatch static-analysis key pool
    /// (projects/lilashift-550/IPCCWATCH-ANALYSIS.md): the
    /// feature exists in that tool and is a plist injection,
    /// but the key-to-feature mapping is NOT individually
    /// established and the group is NOT device-verified, so
    /// user-facing copy must not promise a roaming outcome.
    /// The four switch-style keys are written as booleans;
    /// `IntlDataRoamingExceptions` is an array key — an empty
    /// array is written only when the source profile does not
    /// already carry one, so a real exceptions list is never
    /// overwritten.
    static let roamingBoolValues: [(key: String, value: Bool)] = [
        ("IntlDataRoamingAllowed", true),
        ("ShowVoiceRoamingSwitch", true),
        ("VVMIgnoresIntlDataRoaming", true),
        ("RoamingLockCheck", true),
    ]

    static let roamingExceptionsKey = "IntlDataRoamingExceptions"

    static var roamingKeys: [String] {
        roamingBoolValues.map(\.key) + [roamingExceptionsKey]
    }

    static var injectedKeys: [String] { injectedValues.map(\.key) }

    /// "Show the standalone switch only when the carrier
    /// entitles it." When the source profile carries this gate
    /// as true it suppresses the injected switch, so the
    /// builder removes the key outright (absent == gate off for
    /// every reader, and the original value survives untouched
    /// in carrier-original.plist). Removal is part of the
    /// injection contract and is verified after writing.
    static let entitlementGateKey = "Show5GStandaloneSwitchOnlyWhenEntitled"

    // MARK: Plist primitives

    enum LabError: Error, Equatable {
        case unreadablePlist(String)
        case notADictionary
        case missingPlist
        case notADirectory(String)
        case copyFailed(String)
        case verifyFailed(String)
    }

    /// Detects the serialization format from the magic bytes;
    /// injection preserves whichever format the source used.
    static func plistFormat(of data: Data) -> PropertyListSerialization.PropertyListFormat {
        data.starts(with: [UInt8]("bplist00".utf8)) ? .binary : .xml
    }

    static func parsePlist(_ data: Data) throws -> [String: Any] {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let raw: Any
        do {
            raw = try PropertyListSerialization.propertyList(
                from: data, options: [], format: &format)
        } catch {
            throw LabError.unreadablePlist(error.localizedDescription)
        }
        guard let dict = raw as? [String: Any] else {
            throw LabError.notADictionary
        }
        return dict
    }

    /// True only for a genuine plist boolean true. A plist
    /// integer 1 is a different type and must not pass: on
    /// Darwin both bridge to NSNumber, so the CF type id is
    /// what separates them.
    static func isTrueBool(_ value: Any) -> Bool {
        guard let flag = value as? Bool, flag else { return false }
        #if canImport(Darwin)
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        #endif
        return true
    }

    /// Whether a parsed profile satisfies the lab contract:
    /// every injected key present as boolean true, and the
    /// entitlement gate not in force (absent, or not true).
    static func verifyProfile(_ dict: [String: Any]) -> Bool {
        for (key, expected) in injectedValues {
            guard let value = dict[key], isTrueBool(value) == expected else {
                return false
            }
        }
        for (key, expected) in roamingBoolValues {
            guard let value = dict[key], isTrueBool(value) == expected else {
                return false
            }
        }
        guard dict[roamingExceptionsKey] is [Any] else { return false }
        if let gate = dict[entitlementGateKey], isTrueBool(gate) {
            return false
        }
        return true
    }

    static func verify(plistData data: Data) -> Bool {
        guard let dict = try? parsePlist(data) else { return false }
        return verifyProfile(dict)
    }

    // MARK: Injection

    struct InjectionOutcome: Equatable {
        var data: Data
        /// Keys whose value this pass actually changed (added
        /// or overwritten); empty on an idempotent re-injection.
        var changedKeys: [String] = []
        var entitlementGateRemoved = false
        var entitlementGateWasTrue = false
        var keyCountBefore = 0
        var keyCountAfter = 0
    }

    /// Parses `data` (binary or XML), injects the key set,
    /// re-serializes in the source format, and proves the
    /// result by parsing it back: the contract must hold and
    /// no source key may be lost. Throws without producing
    /// output when any step fails.
    static func inject(into data: Data) throws -> InjectionOutcome {
        let format = plistFormat(of: data)
        let source = try parsePlist(data)
        var dict = source
        var outcome = InjectionOutcome(data: Data())
        outcome.keyCountBefore = source.count

        for (key, value) in injectedValues {
            let existing = dict[key]
            if existing == nil || isTrueBool(existing!) != value {
                outcome.changedKeys.append(key)
            }
            dict[key] = value
        }
        for (key, value) in roamingBoolValues {
            let existing = dict[key]
            if existing == nil || isTrueBool(existing!) != value {
                outcome.changedKeys.append(key)
            }
            dict[key] = value
        }
        if dict[roamingExceptionsKey] == nil {
            dict[roamingExceptionsKey] = [String]()
            outcome.changedKeys.append(roamingExceptionsKey)
        }
        if let gate = dict[entitlementGateKey] {
            outcome.entitlementGateRemoved = true
            outcome.entitlementGateWasTrue = isTrueBool(gate)
            dict.removeValue(forKey: entitlementGateKey)
        }

        let written: Data
        do {
            written = try PropertyListSerialization.data(
                fromPropertyList: dict, format: format, options: 0)
        } catch {
            throw LabError.unreadablePlist(error.localizedDescription)
        }
        // Round-trip proof: what would be read back from disk
        // must satisfy the contract and keep every source key
        // (the removed gate is the single sanctioned loss).
        let reparsed = try parsePlist(written)
        guard verifyProfile(reparsed) else {
            throw LabError.verifyFailed("injected profile failed re-read verification")
        }
        for key in source.keys where key != entitlementGateKey {
            guard reparsed[key] != nil else {
                throw LabError.verifyFailed("source key lost in injection: \(key)")
            }
        }
        outcome.data = written
        outcome.keyCountAfter = reparsed.count
        return outcome
    }

    // MARK: Bundle build

    struct BuildResult: Equatable {
        var ok = false
        /// Technical result line for the log (English).
        var message = ""
        var labBundlePath: String?
        var changedKeys: [String] = []
        var entitlementGateRemoved = false
        var copiedEntries = 0
        /// True when the source was itself a lab bundle and the
        /// build re-based on its preserved original plist.
        var rebuiltFromLab = false
        var warnings: [String] = []
    }

    /// Builds (or rebuilds) the lab bundle for `slot` from the
    /// bundle at `sourceBundle`, installing it as
    /// `labParent/<labBundleName>`. The install is staged: the
    /// new bundle is assembled under a staging name, verified
    /// on disk, and only then renamed into place, so a failed
    /// build leaves any previous lab bundle — and every live
    /// binding — exactly as it was.
    static func buildBundle(sourceBundle: String, labParent: String,
                            slot: CarrierSlot) -> BuildResult {
        var result = BuildResult()
        let labName = labBundleName(for: slot)
        let labPath = labParent + "/" + labName

        // Source must be a real directory carrying a plist.
        var sourceStat = stat()
        guard lstat(sourceBundle, &sourceStat) == 0,
              (sourceStat.st_mode & S_IFMT) == S_IFDIR else {
            result.message = "source bundle is not a directory: \(sourceBundle)"
            return result
        }
        // The base plist: a lab bundle rebuilds from its own
        // preserved original, so repeated builds never stack
        // injections; anything else bases on its carrier.plist.
        let preservedPath = sourceBundle + "/" + originalPlistName
        let carrierPath = sourceBundle + "/" + labPlistName
        let basePath = fileExists(preservedPath) ? preservedPath : carrierPath
        result.rebuiltFromLab = basePath == preservedPath
            && isLabBundleName((sourceBundle as NSString).lastPathComponent)
        guard let baseData = readFile(basePath) else {
            result.message = "no readable \(labPlistName) in source bundle"
            return result
        }
        let injection: InjectionOutcome
        do {
            injection = try inject(into: baseData)
        } catch {
            result.message = "injection failed: \(error)"
            return result
        }
        result.changedKeys = injection.changedKeys
        result.entitlementGateRemoved = injection.entitlementGateRemoved

        // Assemble under a staging name inside the same parent
        // so the final rename is atomic within one directory.
        do {
            try FileManager.default.createDirectory(
                atPath: labParent, withIntermediateDirectories: true)
        } catch {
            result.message = "could not create lab parent: \(error.localizedDescription)"
            return result
        }
        let stagingName = ".\(labName).lilashift-staging-\(UUID().uuidString)"
        let stagingPath = labParent + "/" + stagingName
        func discardStaging() {
            try? FileManager.default.removeItem(atPath: stagingPath)
        }
        do {
            try FileManager.default.createDirectory(
                atPath: stagingPath, withIntermediateDirectories: false)
            result.copiedEntries = try copyBundleContents(
                from: sourceBundle, to: stagingPath,
                skipping: [labPlistName, originalPlistName])
            // The preserved original goes in byte-for-byte,
            // then the injected plist (temp file + rename, so
            // the staging bundle never holds a partial plist).
            try writeAtomically(baseData, to: stagingPath + "/" + originalPlistName)
            try writeAtomically(injection.data, to: stagingPath + "/" + labPlistName)
        } catch {
            discardStaging()
            result.message = "build failed: \(error)"
            return result
        }
        // On-disk verification of the staged bundle before it
        // is allowed to take the real name.
        guard let stagedPlist = readFile(stagingPath + "/" + labPlistName),
              verify(plistData: stagedPlist),
              readFile(stagingPath + "/" + originalPlistName) == baseData else {
            discardStaging()
            result.message = "staged lab bundle failed on-disk verification"
            return result
        }

        // Install: move any previous lab bundle aside, rename
        // the staging bundle into place, drop the old one. A
        // failure mid-install tries to put the old bundle back.
        let trashName = ".\(labName).lilashift-old-\(UUID().uuidString)"
        let trashPath = labParent + "/" + trashName
        var movedAside = false
        if fileExists(labPath) {
            guard rename(labPath, trashPath) == 0 else {
                discardStaging()
                result.message = "could not set the previous lab bundle aside: \(String(cString: strerror(errno)))"
                return result
            }
            movedAside = true
        }
        guard rename(stagingPath, labPath) == 0 else {
            let code = errno
            if movedAside { rename(trashPath, labPath) }
            discardStaging()
            result.message = "could not install the lab bundle: \(String(cString: strerror(code)))"
            return result
        }
        if movedAside, !removeItem(trashPath) {
            result.warnings.append("previous lab bundle left at \(trashName)")
        }
        result.ok = true
        result.warnings.append(
            "roaming key group injected (key pool from static analysis, not device-verified)")
        result.message = "built \(labName) from \(sourceBundle)"
        result.labBundlePath = labPath
        return result
    }

    // MARK: File helpers

    private static func fileExists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    private static func readFile(_ path: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    @discardableResult
    private static func removeItem(_ path: String) -> Bool {
        (try? FileManager.default.removeItem(atPath: path)) != nil
    }

    /// Writes data to `path` via a sibling temp file + rename,
    /// so readers never see a partial file.
    private static func writeAtomically(_ data: Data, to path: String) throws {
        let tempPath = path + ".lilashift-tmp-\(UUID().uuidString)"
        do {
            try data.write(to: URL(fileURLWithPath: tempPath), options: [])
        } catch {
            throw LabError.copyFailed(error.localizedDescription)
        }
        guard rename(tempPath, path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(atPath: tempPath)
            throw LabError.copyFailed(String(cString: strerror(code)))
        }
    }

    /// Recursively copies a bundle's contents, skipping the
    /// named top-level entries (the two plists, which the
    /// builder writes explicitly). Regular files are copied
    /// byte-for-byte, directories recursed with their mode
    /// preserved, symlinks recreated as symlinks. Anything
    /// else aborts the build — a half-copied bundle must never
    /// be installed.
    private static func copyBundleContents(from source: String, to dest: String,
                                           skipping: Set<String>) throws -> Int {
        var count = 0
        let names = try FileManager.default.contentsOfDirectory(atPath: source)
        for name in names {
            if skipping.contains(name) { continue }
            let from = source + "/" + name
            let to = dest + "/" + name
            var st = stat()
            guard lstat(from, &st) == 0 else {
                throw LabError.copyFailed("cannot stat \(name)")
            }
            switch st.st_mode & S_IFMT {
            case S_IFDIR:
                try FileManager.default.createDirectory(
                    atPath: to, withIntermediateDirectories: false)
                chmod(to, st.st_mode & 0o7777)
                count += try copyBundleContents(from: from, to: to, skipping: [])
            case S_IFREG:
                try FileManager.default.copyItem(atPath: from, toPath: to)
                count += 1
            case S_IFLNK:
                guard let target = CarrierBundleEngine.readLink(from) else {
                    throw LabError.copyFailed("cannot read symlink \(name)")
                }
                guard symlink(target, to) == 0 else {
                    throw LabError.copyFailed("cannot recreate symlink \(name)")
                }
                count += 1
            default:
                throw LabError.copyFailed("unsupported entry type: \(name)")
            }
        }
        return count
    }
}
