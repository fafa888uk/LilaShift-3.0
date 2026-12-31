// SPDX-License-Identifier: GPL-3.0-only
//
//  CarrierBundleEngine.swift
//  Per-slot carrier bundle symlink rebinding: backup, rebind,
//  read-back verification, rollback, restore and the reversible
//  BundleLinks directory lock.
//
//  The mechanism follows the design published by CarrierSwitch
//  (campsv, GPL-3.0 — design reference only, see
//  THIRD_PARTY_NOTICES.md): the system decides each SIM slot's
//  carrier bundle through one symlink per slot inside
//  `Library/Carrier Bundles/BundleLinks`, and rebinding that
//  symlink to another bundle already on the device makes the
//  system render that bundle's own configuration (including the
//  standalone 5G / VoNR switches the stock China bundles hide)
//  after a reboot. No carrier bundle file is ever read or
//  modified here; only the two slot symlinks change.
//
//  This engine is LilaShift's own implementation and is stricter
//  than the reference in two ways: the first backup taken for a
//  slot is the slot's permanent original (never pruned, never
//  overwritten, never deletable in-app), and a target that cannot
//  be confirmed to exist is refused unless the caller explicitly
//  opts into an unverified write. The engine is directory-
//  parameterised so the whole state machine is host-testable
//  against a temporary directory; granting sandbox access to the
//  real directory is the store's job (Facet/Hotd0g), the engine
//  itself only issues plain POSIX calls.
//
//  One asymmetry matters (60000017 audit): this engine mutates
//  by renaming directory entries, while the Facet core's file
//  writes go through the shim's in-place hd_write_file. A
//  rename-based switch only completes on a route that may
//  create, rename and delete entries inside BundleLinks itself —
//  so far only an install whose app process runs unsandboxed.
//  Read-only routes (the helper service's grant fallback)
//  inspect fine but fail the first rename with EPERM;
//  `probeEntryWrite` measures that distinction up front instead
//  of discovering it mid-switch.
//

import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Slots and targets

enum CarrierSlot: Int, CaseIterable, Sendable {
    case slot1 = 1
    case slot2 = 2

    /// The only two link names the engine will ever touch.
    /// `OperatorNBundle.bundle` in the same directory is
    /// deliberately out of scope.
    var linkName: String {
        switch self {
        case .slot1: return "Carrier1Bundle.bundle"
        case .slot2: return "Carrier2Bundle.bundle"
        }
    }

    static func isValidLinkName(_ name: String) -> Bool {
        allCases.contains { $0.linkName == name }
    }
}

enum CarrierTargetID: String, CaseIterable, Sendable {
    case cmcc
    case cmhk
    case ctm
    case nonPublic

    /// Candidate paths under the system carrier bundle root, in
    /// preference order: iOS releases differ between the numeric
    /// layout (`46000`) and the named layout (`CMCC_cn.bundle`),
    /// so both are listed and the first confirmed one wins.
    func candidates(systemRoot: String) -> [String] {
        switch self {
        case .cmcc: return [systemRoot + "/46000", systemRoot + "/CMCC_cn.bundle"]
        case .cmhk: return [systemRoot + "/45412", systemRoot + "/CMCC_hk.bundle"]
        case .ctm: return [systemRoot + "/45501", systemRoot + "/CTM_mo.bundle"]
        case .nonPublic: return [systemRoot + "/NonPublicNetwork.bundle"]
        }
    }
}

// MARK: - Status and results

enum CarrierLinkKind: Equatable, Sendable {
    case missing
    case symbolicLink
    case directory
    case regularFile
    case other
}

struct CarrierBackupInfo: Equatable, Sendable {
    let name: String
    let target: String
    /// The slot's permanent first backup (restore-default source).
    let isOriginal: Bool
    /// True for names this engine generated.
    let automatic: Bool
    let savedAt: Date
}

/// Three-state answer for "does the bound bundle still exist"
/// (60000017 audit B item 6): the old boolean conflated "the
/// kernel said no" with "this route cannot see /System at all",
/// and the page turned the second into a false "the bundle no
/// longer exists" alarm on routes that can read the links but
/// not the system bundle folder.
enum CarrierTargetVisibility: Equatable, Sendable {
    case confirmed
    case missing
    case unverifiable(errno: Int32)

    /// The unverifiable case carries the sandbox errno, so it
    /// cannot be tested with `== .unverifiable`; use this.
    var isUnverifiable: Bool {
        if case .unverifiable = self { return true }
        return false
    }
}

struct CarrierSlotStatus: Equatable, Sendable {
    var directoryPath: String = ""
    var directoryExists = false
    var accessReady = false
    var accessError: String?
    var directoryMode: UInt32 = 0
    var linkKind: CarrierLinkKind = .missing
    var linkTarget: String?
    /// Kept in sync with `targetVisibility == .confirmed`.
    var linkTargetExists = false
    var targetVisibility: CarrierTargetVisibility = .missing
    var linkTargetIsDirectory = false
    var backups: [CarrierBackupInfo] = []

    var directoryLocked: Bool { directoryExists && (directoryMode & 0o222) == 0 }
    var originalBackup: CarrierBackupInfo? { backups.first { $0.isOriginal } }
}

struct CarrierOperationResult: Sendable {
    var ok = false
    /// Technical result line for the log (English, not shown in
    /// alerts). User-facing refusals additionally carry a
    /// localized `userMessage`.
    var message = ""
    var userMessage: String?
    var status: CarrierSlotStatus?
    var backupName: String?
    var previousTarget: String?
    var resultingTarget: String?
    var directoryModeBefore: UInt32 = 0
    var directoryModeAfter: UInt32 = 0
    var lockedAfter = false
    var rollbackAttempted = false
    var rollbackSucceeded = false
    var savedCurrentAs: String?
    var warnings: [String] = []
}

// MARK: - Engine

enum CarrierBundleEngine {

    static let originalBackupSuffix = ".lilashift-original.bak"
    static func originalBackupName(for slot: CarrierSlot) -> String {
        slot.linkName + originalBackupSuffix
    }

    // MARK: Path and name validation

    static func isValidAbsolutePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.hasPrefix("/"), !path.contains("\0") else { return false }
        return !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0 == ".." || $0 == "." }
    }

    static func isValidBackupName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\0")
            && name != "." && name != ".."
    }

    static func isAutomaticBackupName(_ name: String, slot: CarrierSlot) -> Bool {
        let link = slot.linkName
        if name == link + originalBackupSuffix { return true }
        let prefix = link + ".lilashift-"
        return name.hasPrefix(prefix) && (name.hasSuffix(".bak") || name.contains(".lilashift-replaced-"))
    }

    // MARK: POSIX helpers

    /// Identity of a directory entry for rename verification.
    /// Deliberately device + inode ONLY: rename() updates the
    /// entry's ctime, so a ctime-bearing identity can never
    /// match after the very rename it is meant to verify (that
    /// mismatch failed every switch at the backup step). Inode
    /// reuse inside one operation is not a realistic race here,
    /// and every use site also verifies the link target.
    private struct FileIdentity: Equatable {
        let device: UInt64
        let inode: UInt64
    }

    private static func lstatMode(_ path: String) -> stat? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return st
    }

    /// The errno an lstat on `path` fails with, or nil when the
    /// entry is there. The three-state target check (60000017)
    /// needs the reason, not just the fact: ENOENT is a real
    /// "gone", anything else is "cannot tell from this route".
    private static func lstatErrno(_ path: String) -> Int32? {
        var st = stat()
        guard lstat(path, &st) != 0 else { return nil }
        return errno
    }

    private static func identity(of st: stat) -> FileIdentity {
        FileIdentity(device: UInt64(st.st_dev), inode: UInt64(st.st_ino))
    }

    private static func identity(ofPath path: String) -> FileIdentity? {
        lstatMode(path).map(identity(of:))
    }

    private static func kind(ofMode mode: mode_t) -> CarrierLinkKind {
        switch mode & S_IFMT {
        case S_IFLNK: return .symbolicLink
        case S_IFDIR: return .directory
        case S_IFREG: return .regularFile
        default: return .other
        }
    }

    /// readlink with the string the link carries, or nil.
    static func readLink(_ path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = readlink(path, &buffer, buffer.count - 1)
        guard length > 0, length < buffer.count else { return nil }
        return String(bytes: buffer.prefix(length).map { UInt8(bitPattern: $0) },
                      encoding: .utf8)
    }

    private static func errnoText(_ code: Int32) -> String {
        String(cString: strerror(code))
    }

    // MARK: Inspection

    static func inspect(directory: String, slot: CarrierSlot) -> CarrierSlotStatus {
        var status = CarrierSlotStatus()
        status.directoryPath = directory
        guard isValidAbsolutePath(directory) else {
            status.accessError = "invalid BundleLinks path"
            return status
        }
        guard let dirStat = lstatMode(directory) else {
            status.accessError = errno == ENOENT
                ? "BundleLinks directory not found"
                : "cannot read BundleLinks: \(errnoText(errno))"
            return status
        }
        guard kind(ofMode: dirStat.st_mode) == .directory else {
            status.accessError = "BundleLinks path is not a directory"
            return status
        }
        status.directoryExists = true
        status.directoryMode = UInt32(dirStat.st_mode & 0o7777)

        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory)
        } catch {
            status.accessError = "cannot list BundleLinks: \(error.localizedDescription)"
            return status
        }
        status.accessReady = true

        let linkPath = directory + "/" + slot.linkName
        if let linkStat = lstatMode(linkPath) {
            status.linkKind = kind(ofMode: linkStat.st_mode)
            if status.linkKind == .symbolicLink {
                status.linkTarget = readLink(linkPath)
                if status.linkTarget?.isEmpty != false {
                    status.linkKind = .other
                    status.linkTarget = nil
                } else if let target = status.linkTarget {
                    if let targetStat = lstatMode(target) {
                        status.targetVisibility = .confirmed
                        status.linkTargetExists = true
                        status.linkTargetIsDirectory = kind(ofMode: targetStat.st_mode) == .directory
                    } else {
                        // ENOENT means the bundle really is
                        // gone; any other errno (EPERM/EACCES
                        // from a route that cannot see /System)
                        // is "unverifiable", never "deleted"
                        // (60000017 audit B item 6).
                        let code = errno
                        status.targetVisibility = code == ENOENT
                            ? .missing : .unverifiable(errno: code)
                    }
                }
            }
        }

        var backups: [CarrierBackupInfo] = []
        for name in names {
            guard name.hasPrefix(slot.linkName + "."), name != slot.linkName else { continue }
            let candidate = directory + "/" + name
            guard let candidateStat = lstatMode(candidate),
                  kind(ofMode: candidateStat.st_mode) == .symbolicLink,
                  let target = readLink(candidate), !target.isEmpty else { continue }
            #if canImport(Darwin)
            let saved = Date(timeIntervalSince1970:
                TimeInterval(candidateStat.st_ctimespec.tv_sec))
            #else
            let saved = Date(timeIntervalSince1970:
                TimeInterval(candidateStat.st_ctim.tv_sec))
            #endif
            backups.append(CarrierBackupInfo(
                name: name,
                target: target,
                isOriginal: name == originalBackupName(for: slot),
                automatic: isAutomaticBackupName(name, slot: slot),
                savedAt: saved))
        }
        // The original backup sorts first; the rest newest first.
        backups.sort {
            if $0.isOriginal != $1.isOriginal { return $0.isOriginal }
            if $0.savedAt != $1.savedAt { return $0.savedAt > $1.savedAt }
            return $0.name > $1.name
        }
        status.backups = backups
        return status
    }

    // MARK: Target resolution

    /// Conservative resolution (stricter than the reference):
    /// a candidate counts as confirmed when lstat sees it, or
    /// when its parent directory can be listed and names it.
    /// When the parent cannot be read at all (the sandbox may
    /// hide /System paths), the first candidate comes back
    /// unverified and the caller decides whether that is
    /// acceptable — the store refuses by default.
    static func resolveTarget(candidates: [String])
        -> (path: String, verified: Bool)? {
        let valid = candidates.filter { isValidAbsolutePath($0) }
        guard !valid.isEmpty else { return nil }
        for candidate in valid {
            if lstatMode(candidate) != nil { return (candidate, true) }
        }
        let parent = (valid[0] as NSString).deletingLastPathComponent
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: parent) {
            for candidate in valid
            where entries.contains((candidate as NSString).lastPathComponent) {
                return (candidate, true)
            }
            return nil
        }
        if lstatErrno(parent) == ENOENT { return nil }
        return (valid[0], false)
    }

    // MARK: Directory mode

    @discardableResult
    private static func setDirectoryMode(_ directory: String, _ mode: UInt32) -> Bool {
        chmod(directory, mode_t(mode & 0o7777)) == 0
    }

    /// Sets an exact directory mode (used to put back the mode
    /// recorded before the first lock after a full restore).
    @discardableResult
    static func setDirectoryModeValue(directory: String, mode: UInt32) -> Bool {
        setDirectoryMode(directory, mode)
    }

    /// The reversibility probe: a no-op chmod to the directory's
    /// current mode. Locking is only offered when this passes —
    /// some access routes can chmod a directory shut but not
    /// back open, and a locked BundleLinks the user cannot undo
    /// is worse than no lock at all.
    static func probeDirectoryModeControl(directory: String) -> Bool {
        guard let st = lstatMode(directory) else { return false }
        return setDirectoryMode(directory, UInt32(st.st_mode & 0o7777))
    }

    // MARK: Entry-write probe

    /// What the harmless entry-write probe concluded about the
    /// current access route (60000017 audit B item 5). The probe
    /// runs the exact mutation shape a rebind needs — create a
    /// symlink, read it back, rename it, delete it — on a
    /// throwaway name, so the page can say up front whether
    /// applying a binding can work at all, and why not when it
    /// cannot: EPERM with discretionary access allowing the
    /// write means the sandbox refused; EACCES where the mode
    /// bits themselves refuse is a plain permission problem;
    /// EPERM while file *contents* are writable (access(W_OK)
    /// passes) is the helper-service shape — data may be written
    /// in place, directory entries may not change.
    enum EntryWriteVerdict: Equatable, Sendable {
        case available
        case deniedBySandbox
        case deniedByDAC
        case dataWriteOnly
        case notProbed(String)
        case failed(Int32)
    }

    struct EntryWriteProbe: Equatable, Sendable {
        var verdict: EntryWriteVerdict = .notProbed("not run")
        /// One line per probe step with its outcome, for the log.
        var steps: [String] = []
        var directoryOwnerUID: UInt32 = 0
        var directoryGroupID: UInt32 = 0
        var processUID: UInt32 = 0
        var accessWritable = false
    }

    static let probeNamePrefix = ".lilashift-probe-"

    static func probeEntryWrite(directory: String) -> EntryWriteProbe {
        var probe = EntryWriteProbe()
        probe.processUID = UInt32(getuid())
        guard let dirStat = lstatMode(directory) else {
            probe.verdict = .failed(errno)
            return probe
        }
        probe.directoryOwnerUID = UInt32(dirStat.st_uid)
        probe.directoryGroupID = UInt32(dirStat.st_gid)
        let mode = UInt32(dirStat.st_mode & 0o777)
        if (mode & 0o222) == 0 {
            // A locked directory refuses entry writes by design;
            // probing it would only report the lock.
            probe.verdict = .notProbed("directory locked")
            return probe
        }
        probe.accessWritable = access(directory, W_OK) == 0
        // Remove leftovers from an earlier probe that died
        // mid-sequence before it could clean up.
        if let names = try? FileManager.default.contentsOfDirectory(atPath: directory) {
            for name in names where name.hasPrefix(probeNamePrefix) {
                unlink(directory + "/" + name)
            }
        }
        let stamp = String(UUID().uuidString.prefix(8))
        let probeA = directory + "/" + probeNamePrefix + stamp + "-a"
        let probeB = directory + "/" + probeNamePrefix + stamp + "-b"
        func cleanup() { unlink(probeA); unlink(probeB) }
        func classify(_ code: Int32) -> EntryWriteVerdict {
            // Would plain discretionary access allow the write?
            // (Owner match, effective-group match, or the other
            // bit; supplementary groups are not consulted.)
            let ownerWritable = probe.directoryOwnerUID == probe.processUID
                && (mode & 0o200) != 0
            let groupWritable = probe.directoryGroupID == UInt32(getegid())
                && (mode & 0o020) != 0
            let dacWritable = ownerWritable || groupWritable || (mode & 0o002) != 0
            if code == EPERM, probe.accessWritable { return .dataWriteOnly }
            if code == EPERM { return dacWritable ? .deniedBySandbox : .deniedByDAC }
            if code == EACCES { return dacWritable ? .deniedBySandbox : .deniedByDAC }
            return .failed(code)
        }
        if symlink("/System/Library/Carrier Bundles/iPhone", probeA) != 0 {
            let code = errno
            probe.steps.append("symlink: errno \(code) (\(errnoText(code)))")
            probe.verdict = classify(code)
            cleanup()
            return probe
        }
        probe.steps.append("symlink: ok")
        guard lstatMode(probeA) != nil, readLink(probeA) != nil else {
            probe.steps.append("lstat/readlink: failed")
            probe.verdict = .failed(EIO)
            cleanup()
            return probe
        }
        probe.steps.append("lstat/readlink: ok")
        if rename(probeA, probeB) != 0 {
            let code = errno
            probe.steps.append("rename: errno \(code) (\(errnoText(code)))")
            probe.verdict = classify(code)
            cleanup()
            return probe
        }
        probe.steps.append("rename: ok")
        if unlink(probeB) != 0 {
            let code = errno
            probe.steps.append("unlink: errno \(code) (\(errnoText(code)))")
            probe.verdict = classify(code)
            cleanup()
            return probe
        }
        probe.steps.append("unlink: ok")
        probe.verdict = .available
        return probe
    }

    /// Localized explanation attached to a write step the kernel
    /// refused with EPERM/EACCES (60000017 audit B item 7): on a
    /// read-only route the first rename is where a switch dies,
    /// and the alert must name the route as the cause instead of
    /// leaving a bare errno for the user to decode.
    static func writeDeniedUserMessage(_ code: Int32) -> String? {
        guard code == EPERM || code == EACCES else { return nil }
        return L("This access route cannot change the links inside BundleLinks, so nothing was changed. The system said:")
            + " " + errnoText(code)
    }

    static func setLocked(directory: String, slot: CarrierSlot, locked: Bool)
        -> CarrierOperationResult {
        let before = inspect(directory: directory, slot: slot)
        guard before.directoryExists else {
            return failure("BundleLinks directory not found", status: before)
        }
        guard before.accessReady else {
            return failure(before.accessError ?? "no access to BundleLinks", status: before)
        }
        let currentMode = before.directoryMode & 0o777
        let currentlyLocked = (currentMode & 0o222) == 0
        if currentlyLocked == locked {
            var result = success(locked
                ? "BundleLinks is already locked"
                : "BundleLinks is already unlocked", status: before)
            result.directoryModeBefore = currentMode
            result.directoryModeAfter = currentMode
            result.lockedAfter = locked
            return result
        }
        if locked, !probeDirectoryModeControl(directory: directory) {
            return failure(
                "This access route cannot be verified to unlock the directory afterwards, so it was not locked.",
                status: before)
        }
        let targetMode = locked ? UInt32(0o555) : (currentMode | 0o200)
        let ok = setDirectoryMode(directory, targetMode)
        let code = errno
        let after = inspect(directory: directory, slot: slot)
        var result = ok
            ? success(locked ? "BundleLinks locked (0555)" : "BundleLinks unlocked",
                      status: after)
            : failure("Could not \(locked ? "lock" : "unlock") BundleLinks: \(errnoText(code))",
                      status: after)
        result.directoryModeBefore = currentMode
        result.directoryModeAfter = after.directoryMode
        result.lockedAfter = locked && ok
        return result
    }

    // MARK: Backup naming

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private static func uniqueSuffix() -> String {
        String(UUID().uuidString.prefix(6)).uppercased()
    }

    /// The backup name for the next switch: the permanent
    /// original name when this slot has no LilaShift backup yet,
    /// a timestamped name afterwards. The original is never
    /// reused or overwritten.
    static func nextBackupName(directory: String, slot: CarrierSlot,
                               status: CarrierSlotStatus) -> String {
        let hasLilaShiftBackup = status.backups.contains { $0.automatic }
        if !hasLilaShiftBackup {
            return originalBackupName(for: slot)
        }
        return "\(slot.linkName).lilashift-\(timestamp())-\(uniqueSuffix()).bak"
    }

    // MARK: Switch

    static func switchLink(directory: String, slot: CarrierSlot,
                           target: String, lockDirectory: Bool,
                           allowUnverifiedTarget: Bool) -> CarrierOperationResult {
        var warnings: [String] = []
        let before = inspect(directory: directory, slot: slot)
        guard before.accessReady else {
            return failure(before.accessError ?? "no access to BundleLinks", status: before)
        }
        guard isValidAbsolutePath(target) else {
            return failure("invalid target path", status: before)
        }
        guard before.linkKind != .missing else {
            return failure("\(slot.linkName) not found; nothing was changed", status: before)
        }
        guard before.linkKind == .symbolicLink, let oldTarget = before.linkTarget else {
            return failure(
                "Current \(slot.linkName) is not a symbolic link; nothing was changed to protect the existing data.",
                status: before)
        }
        if oldTarget == target {
            return failure("Already bound to this target", status: before)
        }
        // Target existence, conservatively: a plain ENOENT is a
        // hard refusal; an unreadable /System path only proceeds
        // when the caller opted into unverified writes.
        if lstatMode(target) == nil {
            if errno == ENOENT {
                return failure("Target does not exist: \(target)", status: before)
            }
            if !allowUnverifiedTarget {
                return failure(
                    "The target cannot be confirmed to exist from this access route: \(target)",
                    status: before)
            }
            warnings.append("Target existence could not be confirmed; the symlink points at it on trust.")
        }

        let backupName = nextBackupName(directory: directory, slot: slot, status: before)
        let linkPath = directory + "/" + slot.linkName
        let backupPath = directory + "/" + backupName
        guard lstatMode(backupPath) == nil else {
            return failure("Backup name already exists: \(backupName)", status: before)
        }

        // Temporarily open owner-write on a locked directory;
        // every exit path restores the recorded mode.
        let originalMode = before.directoryMode & 0o777
        let wasLocked = (originalMode & 0o200) == 0
        if wasLocked, !setDirectoryMode(directory, originalMode | 0o200) {
            return failure("Could not temporarily unlock the directory: \(errnoText(errno))",
                           status: before)
        }
        func finish(_ result: CarrierOperationResult) -> CarrierOperationResult {
            var result = result
            result.backupName = backupName
            result.previousTarget = oldTarget
            result.directoryModeBefore = originalMode
            result.directoryModeAfter = result.status?.directoryMode ?? originalMode
            result.warnings = warnings + result.warnings
            return result
        }

        // Step 1: move the live link aside under the backup name,
        // checking the moved entry is still the link we inspected.
        guard let oldIdentity = identity(ofPath: linkPath) else {
            if wasLocked { setDirectoryMode(directory, originalMode) }
            return finish(failure("Could not inspect the current link", status: before))
        }
        guard rename(linkPath, backupPath) == 0 else {
            let code = errno
            if wasLocked { setDirectoryMode(directory, originalMode) }
            var result = failure("Could not back up the current link: \(errnoText(code))",
                                 status: inspect(directory: directory, slot: slot))
            result.userMessage = writeDeniedUserMessage(code)
            return finish(result)
        }
        guard identity(ofPath: backupPath) == oldIdentity else {
            // The rename landed but what sits at the backup name
            // is not the link we inspected (a race swapped it).
            // Put it back if it is still a symlink to the old
            // target, and change nothing else.
            if kind(ofMode: lstatMode(backupPath)?.st_mode ?? 0) == .symbolicLink,
               readLink(backupPath) == oldTarget {
                rename(backupPath, linkPath)
            }
            if wasLocked { setDirectoryMode(directory, originalMode) }
            return finish(failure(
                "The backup did not verify as the original link; the switch was not performed.",
                status: inspect(directory: directory, slot: slot)))
        }

        // Step 2: create the new link under a temporary name and
        // rename it into place (atomic within the directory).
        let tempName = ".\(slot.linkName).lilashift-\(UUID().uuidString)"
        let tempPath = directory + "/" + tempName
        var madeIdentity: FileIdentity?
        if symlink(target, tempPath) == 0 {
            madeIdentity = identity(ofPath: tempPath)
        }
        guard let newIdentity = madeIdentity else {
            let code = errno
            let rolled = rollback(directory: directory, slot: slot, backupName: backupName,
                                  madeIdentity: nil, expectedTarget: target,
                                  wasLocked: wasLocked, originalMode: originalMode,
                                  warnings: &warnings)
            var result = failure("Could not create the new symlink: \(errnoText(code))",
                                 status: inspect(directory: directory, slot: slot))
            result.userMessage = writeDeniedUserMessage(code)
            result.rollbackAttempted = true
            result.rollbackSucceeded = rolled
            return finish(result)
        }
        guard rename(tempPath, linkPath) == 0 else {
            let code = errno
            unlink(tempPath)
            let rolled = rollback(directory: directory, slot: slot, backupName: backupName,
                                  madeIdentity: nil, expectedTarget: target,
                                  wasLocked: wasLocked, originalMode: originalMode,
                                  warnings: &warnings)
            var result = failure("Could not activate the new link: \(errnoText(code))",
                                 status: inspect(directory: directory, slot: slot))
            result.userMessage = writeDeniedUserMessage(code)
            result.rollbackAttempted = true
            result.rollbackSucceeded = rolled
            return finish(result)
        }

        // Step 3: read back. A mismatch rolls the switch back.
        let readBack = readLink(linkPath)
        guard readBack == target else {
            warnings.append("Read-back mismatch: expected \(target), found \(readBack ?? "(empty)")")
            let rolled = rollback(directory: directory, slot: slot, backupName: backupName,
                                  madeIdentity: newIdentity, expectedTarget: target,
                                  wasLocked: wasLocked, originalMode: originalMode,
                                  warnings: &warnings)
            var result = failure("The new symlink did not verify; rollback was attempted.",
                                 status: inspect(directory: directory, slot: slot))
            result.rollbackAttempted = true
            result.rollbackSucceeded = rolled
            return finish(result)
        }

        // Step 4: optional lock (probe first), else restore the
        // mode the directory had before the temporary unlock.
        var locked = false
        if lockDirectory {
            if !probeDirectoryModeControl(directory: directory) {
                warnings.append("Switched, but BundleLinks was not locked: this access route cannot be verified to unlock it afterwards.")
            } else if setDirectoryMode(directory, 0o555) {
                locked = true
            } else {
                warnings.append("Switched, but locking BundleLinks failed: \(errnoText(errno))")
            }
        }
        if !locked, wasLocked {
            if !setDirectoryMode(directory, originalMode) {
                warnings.append("Switched, but restoring the directory mode failed: \(errnoText(errno))")
            }
        }

        let after = inspect(directory: directory, slot: slot)
        var result = success("Bound \(slot.linkName) to \(target)", status: after)
        result.resultingTarget = target
        result.lockedAfter = locked
        return finish(result)
    }

    /// Undoes a switch whose new link is in place (or missing):
    /// removes only the link this engine just made (identity and
    /// target both checked), then renames the backup back.
    private static func rollback(directory: String, slot: CarrierSlot,
                                 backupName: String,
                                 madeIdentity: FileIdentity?,
                                 expectedTarget: String,
                                 wasLocked: Bool, originalMode: UInt32,
                                 warnings: inout [String]) -> Bool {
        let linkPath = directory + "/" + slot.linkName
        let backupPath = directory + "/" + backupName
        var linkHandled = true
        if let current = lstatMode(linkPath) {
            let isOurs = kind(ofMode: current.st_mode) == .symbolicLink
                && readLink(linkPath) == expectedTarget
                && (madeIdentity == nil || identity(of: current) == madeIdentity)
            if !isOurs {
                linkHandled = false
                warnings.append("Rollback found the link changed by another operation; it was left untouched. Check the backup.")
            } else if unlink(linkPath) != 0 {
                linkHandled = false
                warnings.append("Rollback could not remove the new link: \(errnoText(errno))")
            }
        } else if errno != ENOENT {
            linkHandled = false
            warnings.append("Rollback could not inspect the new link: \(errnoText(errno))")
        }
        var restored = false
        if linkHandled, let backupStat = lstatMode(backupPath),
           kind(ofMode: backupStat.st_mode) == .symbolicLink {
            restored = rename(backupPath, linkPath) == 0
            if !restored {
                warnings.append("Rollback could not restore the original link: \(errnoText(errno))")
            }
        } else if linkHandled {
            warnings.append("Rollback could not find the backup symlink")
        }
        if wasLocked { setDirectoryMode(directory, originalMode) }
        return restored
    }

    // MARK: Restore

    static func restoreBackup(directory: String, slot: CarrierSlot,
                              backupName: String,
                              restoreDirectoryMode: UInt32) -> CarrierOperationResult {
        var warnings: [String] = []
        let before = inspect(directory: directory, slot: slot)
        guard before.accessReady else {
            return failure(before.accessError ?? "no access to BundleLinks", status: before)
        }
        guard isValidBackupName(backupName),
              let backup = before.backups.first(where: { $0.name == backupName }) else {
            return failure("Backup not found, or no longer a valid symlink", status: before)
        }
        let linkPath = directory + "/" + slot.linkName
        let backupPath = directory + "/" + backupName
        let requestedMode = (restoreDirectoryMode & 0o777) != 0
            ? (restoreDirectoryMode & 0o777) : UInt32(0o755)
        let originalMode = before.directoryMode & 0o777
        let wasLocked = (originalMode & 0o200) == 0

        // Already pointing at the backup's target: only the
        // final directory mode remains to apply.
        if before.linkKind == .symbolicLink, before.linkTarget == backup.target {
            if !setDirectoryMode(directory, requestedMode) {
                warnings.append("Already on this configuration, but setting the directory mode failed: \(errnoText(errno))")
            }
            let after = inspect(directory: directory, slot: slot)
            var result = success("Already bound to this backup's configuration", status: after)
            result.backupName = backupName
            result.previousTarget = before.linkTarget
            result.resultingTarget = before.linkTarget
            result.directoryModeBefore = originalMode
            result.directoryModeAfter = after.directoryMode
            result.warnings = warnings
            return result
        }
        guard before.linkKind == .symbolicLink || before.linkKind == .missing else {
            return failure(
                "Current \(slot.linkName) is not a symbolic link; nothing was changed to protect the existing data.",
                status: before)
        }
        if wasLocked, !setDirectoryMode(directory, originalMode | 0o200) {
            return failure("Could not temporarily unlock the directory: \(errnoText(errno))",
                           status: before)
        }
        guard let backupIdentity = identity(ofPath: backupPath) else {
            if wasLocked { setDirectoryMode(directory, originalMode) }
            return failure("Could not inspect the backup", status: before)
        }

        // Set the current link aside under a generated name so a
        // failed restore can put everything back.
        var savedName: String?
        var savedIdentity: FileIdentity?
        if before.linkKind == .symbolicLink {
            guard let currentIdentity = identity(ofPath: linkPath) else {
                if wasLocked { setDirectoryMode(directory, originalMode) }
                return failure("Could not inspect the current link", status: before)
            }
            let name = "\(slot.linkName).lilashift-replaced-\(timestamp())-\(uniqueSuffix())"
            let savedPath = directory + "/" + name
            guard rename(linkPath, savedPath) == 0 else {
                let code = errno
                if wasLocked { setDirectoryMode(directory, originalMode) }
                var result = failure("Could not set the current link aside: \(errnoText(code))",
                                     status: before)
                result.userMessage = writeDeniedUserMessage(code)
                return result
            }
            guard identity(ofPath: savedPath) == currentIdentity else {
                if let st = lstatMode(savedPath),
                   kind(ofMode: st.st_mode) == .symbolicLink,
                   readLink(savedPath) == before.linkTarget {
                    rename(savedPath, linkPath)
                }
                if wasLocked { setDirectoryMode(directory, originalMode) }
                return failure(
                    "The current link could not be verified after being set aside; the restore was not performed.",
                    status: before)
            }
            savedName = name
            savedIdentity = currentIdentity
        }

        func undoAfterFailedRestore() -> Bool {
            var ok = true
            if lstatMode(backupPath) == nil,
               let current = lstatMode(linkPath),
               kind(ofMode: current.st_mode) == .symbolicLink,
               readLink(linkPath) == backup.target {
                ok = rename(linkPath, backupPath) == 0 && ok
            }
            if let savedName, let savedIdentity {
                let savedPath = directory + "/" + savedName
                if identity(ofPath: savedPath) == savedIdentity {
                    ok = rename(savedPath, linkPath) == 0 && ok
                } else {
                    ok = false
                }
            }
            if wasLocked { setDirectoryMode(directory, originalMode) }
            return ok
        }

        guard rename(backupPath, linkPath) == 0 else {
            let code = errno
            let undone = undoAfterFailedRestore()
            let after = inspect(directory: directory, slot: slot)
            var result = failure("Could not restore the backup: \(errnoText(code))",
                                 status: after)
            result.userMessage = writeDeniedUserMessage(code)
            result.rollbackAttempted = true
            result.rollbackSucceeded = undone
                && after.linkKind == .symbolicLink
                && after.linkTarget == before.linkTarget
            result.warnings = warnings
            return result
        }
        guard identity(ofPath: linkPath) == backupIdentity else {
            let undone = undoAfterFailedRestore()
            let after = inspect(directory: directory, slot: slot)
            var result = failure(
                "The restored entry did not verify as the backup; the restore was undone.",
                status: after)
            result.rollbackAttempted = true
            result.rollbackSucceeded = undone
                && after.linkKind == .symbolicLink
                && after.linkTarget == before.linkTarget
            result.warnings = warnings
            return result
        }
        guard readLink(linkPath) == backup.target else {
            warnings.append("Restore read-back mismatch; the restore was undone.")
            let undone = undoAfterFailedRestore()
            let after = inspect(directory: directory, slot: slot)
            var result = failure("The restored symlink did not verify; the restore was undone.",
                                 status: after)
            result.rollbackAttempted = true
            result.rollbackSucceeded = undone
            result.warnings = warnings
            return result
        }

        if !setDirectoryMode(directory, requestedMode) {
            warnings.append("Restored, but setting the directory mode failed: \(errnoText(errno))")
        }
        let after = inspect(directory: directory, slot: slot)
        var result = success("Restored the backup configuration", status: after)
        result.backupName = backupName
        result.previousTarget = before.linkTarget
        result.resultingTarget = backup.target
        result.savedCurrentAs = savedName
        result.directoryModeBefore = originalMode
        result.directoryModeAfter = after.directoryMode
        result.lockedAfter = after.directoryMode == 0o555
        result.warnings = warnings
        return result
    }

    // MARK: Delete backups

    /// Deletes named backups of one slot. Refuses outright when
    /// the live link is missing or not a symlink (a backup is
    /// then the only way back), when a name is not a listed
    /// backup, or when the slot's original backup is among the
    /// names — the original is permanent by design.
    static func deleteBackups(directory: String, slot: CarrierSlot,
                              backupNames: [String]) -> CarrierOperationResult {
        let before = inspect(directory: directory, slot: slot)
        guard before.accessReady else {
            return failure(before.accessError ?? "no access to BundleLinks", status: before)
        }
        guard before.linkKind == .symbolicLink else {
            return failure(
                "The current \(slot.linkName) is missing or not a symbolic link. Restore a configuration before deleting backups.",
                status: before)
        }
        var names: [String] = []
        for name in backupNames where !names.contains(name) { names.append(name) }
        guard !names.isEmpty else {
            return failure("No backups selected", status: before)
        }
        if let original = before.originalBackup, names.contains(original.name) {
            return failure(
                "The original backup is kept permanently and cannot be deleted here.",
                status: before)
        }
        let listed = Set(before.backups.map(\.name))
        guard names.allSatisfy(listed.contains) else {
            return failure("A selected backup no longer exists; nothing was deleted.",
                           status: before)
        }
        let originalMode = before.directoryMode & 0o777
        let wasLocked = (originalMode & 0o200) == 0
        if wasLocked, !setDirectoryMode(directory, originalMode | 0o200) {
            return failure("Could not temporarily unlock the directory: \(errnoText(errno))",
                           status: before)
        }
        var warnings: [String] = []
        var deleted = 0
        for name in names {
            let path = directory + "/" + name
            guard let st = lstatMode(path), kind(ofMode: st.st_mode) == .symbolicLink else {
                warnings.append("\(name) is no longer a symbolic link")
                continue
            }
            if unlink(path) == 0 { deleted += 1 } else {
                warnings.append("\(name) could not be deleted: \(errnoText(errno))")
            }
        }
        if wasLocked, !setDirectoryMode(directory, originalMode) {
            warnings.append("Restoring the directory mode failed; BundleLinks is currently unlocked: \(errnoText(errno))")
        }
        let after = inspect(directory: directory, slot: slot)
        var result = deleted == names.count
            ? success("Deleted \(deleted) backup(s)", status: after)
            : failure("Deleted \(deleted) of \(names.count) backup(s)", status: after)
        result.directoryModeBefore = originalMode
        result.directoryModeAfter = after.directoryMode
        result.warnings = warnings
        return result
    }

    // MARK: Display names and operator codes

    /// Human-readable name for a bound bundle path. Unknown
    /// bundles show their raw folder name rather than a guess.
    static func displayName(forTarget target: String?) -> String {
        guard let target, !target.isEmpty else { return "Unknown" }
        let trimmed = target.hasSuffix("/") ? String(target.dropLast()) : target
        switch (trimmed as NSString).lastPathComponent {
        case "46000", "CMCC_cn.bundle": return "China Mobile (CMCC)"
        case "46007": return "China Mobile (CMCC)"
        case "46001", "ChinaUnicom_cn.bundle": return "China Unicom"
        case "46011", "ChinaTelecom_USIM_cn.bundle", "ChinaTelecom_cn.bundle":
            return "China Telecom"
        case "46015", "ChinaBroadcast_cn.bundle": return "China Broadnet"
        case "45412", "CMCC_hk.bundle": return "CMHK"
        case "45501", "CTM_mo.bundle": return "CTM"
        case "NonPublicNetwork.bundle": return "NonPublicNetwork"
        case "CarrierLab.bundle", "CarrierLab1.bundle", "CarrierLab2.bundle":
            return "Local lab profile"
        case let name: return name
        }
    }

    /// The carrier code (MCC+MNC) a known bundle belongs to, for
    /// status display. Nil for bundles the table does not know —
    /// the UI then shows the raw binding instead of a guess.
    static func operatorCode(forTarget target: String?) -> String? {
        guard let target, !target.isEmpty else { return nil }
        let trimmed = target.hasSuffix("/") ? String(target.dropLast()) : target
        switch (trimmed as NSString).lastPathComponent {
        case "46000", "CMCC_cn.bundle": return "46000"
        case "46007": return "46007"
        case "46001", "ChinaUnicom_cn.bundle": return "46001"
        case "46011", "ChinaTelecom_USIM_cn.bundle", "ChinaTelecom_cn.bundle":
            return "46011"
        case "46015", "ChinaBroadcast_cn.bundle": return "46015"
        case "45412", "CMCC_hk.bundle": return "45412"
        case "45501", "CTM_mo.bundle": return "45501"
        default: return nil
        }
    }

    // MARK: Result helpers

    private static func success(_ message: String, status: CarrierSlotStatus?)
        -> CarrierOperationResult {
        CarrierOperationResult(ok: true, message: message, status: status)
    }

    private static func failure(_ message: String, status: CarrierSlotStatus?)
        -> CarrierOperationResult {
        CarrierOperationResult(ok: false, message: message, status: status)
    }
}
