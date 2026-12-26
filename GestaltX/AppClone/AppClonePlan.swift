// SPDX-License-Identifier: GPL-3.0-only
// App Clone (roadmap batch 2, item 19): multi-open by renaming a
// user-supplied IPA to a user-chosen clone identifier, re-signing
// it with the saved material and installing it beside the
// original through the existing signing pipeline.
//
// This module is deliberately built ONLY on the public call
// surface of the existing signing machinery — it never edits
// GestaltX/Signing/ or SigningEngine:
//   * SigningPolicy.renamePlan builds the identifier mapping
//     (the same plan the certificate-bound rename flow uses);
//   * SigningPolicy.matches / validID / isExplicitIdentifier
//     judge profile coverage and identifier shape;
//   * SigningCenter.installPending(pending, renameTarget:,
//     enhancements:) performs the sign + install, with the
//     clone display name carried by SigningEnhancements.
// The one shape the existing machinery cannot serve is a
// package whose original identifier is ALREADY signable as-is
// (a full-wildcard profile, or a profile bound to the original
// identifier): SigningWorker only applies a confirmed rename
// when the package cannot sign under its own identifier, so a
// rename target is ignored there. evaluate() detects that case
// and refuses up front instead of silently installing an
// un-renamed copy; serving it needs a SigningWorker change,
// which is out of this module's mandate (see the stage report).
import Foundation

/// Localized one-liners for the clone flow, in the same
/// zh/en pair style as the signing center's copy helper.
func cloneCopy(_ zh: String, _ en: String) -> String {
    LilaCopy.localized(zh, en)
}

/// One persisted clone plan: the original identifier, the
/// clone identifier it was (and will again be) renamed to, the
/// distinguishing display name, the full component mapping and
/// the profile pattern that covered the clone identifier.
/// Saved on disk so an updated original IPA can be re-cloned
/// under the SAME plan — the installed clone is keyed by the
/// clone identifier in the signed-app registry (its record
/// carries renamedFrom), and re-signing it under a different
/// identifier would orphan its data container.
struct AppClonePlan: Codable, Equatable, Sendable {
    var originalID: String
    var cloneID: String
    var displayName: String
    /// Original component identifier -> clone identifier,
    /// including the main app itself.
    var componentMapping: [String: String]
    /// Identifier pattern of the saved profile that covered
    /// the clone identifier when the plan was made.
    var coveringProfilePattern: String
    var createdAt: Date
    var updatedAt: Date

    /// The rename plan the signing engine will rebuild at
    /// sign time; identical in shape to the stored mapping.
    var renamePlan: SigningPolicy.RenamePlan {
        SigningPolicy.RenamePlan(
            originalMainID: originalID, renamedMainID: cloneID,
            componentIDs: componentMapping)
    }
}

/// Why a clone plan cannot be made with the saved material.
/// Every case is a named, user-visible refusal — the flow
/// never falls back to installing an un-renamed package.
enum AppCloneBlock: Error, Equatable, Sendable {
    /// LilaShift itself is never cloned (the engine refuses
    /// to rename it, and a second copy would fight the
    /// original's renewal machinery).
    case lilaShiftItself
    /// The chosen clone identifier is not a valid bundle
    /// identifier, or equals the original.
    case invalidCloneID
    /// The distinguishing display name failed the signing
    /// enhancements validation (empty, over-long, control
    /// characters).
    case invalidDisplayName
    /// No saved, unexpired profile containing the saved
    /// certificate exists at all.
    case noUsableMaterial
    /// A usable profile already covers the ORIGINAL
    /// identifier, so the existing pipeline would sign the
    /// package as-is and ignore the rename (full-wildcard
    /// profile, or a profile bound to the original id).
    case originalSignableAsIs(pattern: String)
    /// Every usable profile is bound to one explicit
    /// identifier and none of them is the clone identifier:
    /// a bound-identifier certificate can only ever produce
    /// the one identifier it is bound to.
    case boundCertificateOnly
    /// Usable wildcard profiles exist but none covers the
    /// chosen clone identifier.
    case cloneIDNotCovered(wildcards: [String])
    /// The rename plan could not be built: some component
    /// sits outside the original identifier's prefix, or a
    /// renamed component identifier would be invalid.
    case componentsNotRenameable
    /// A different app already occupies the clone identifier
    /// on the device (or in the signed registry) — installing
    /// would replace it.
    case cloneIDInstalled(String)

    var userMessage: String {
        switch self {
        case .lilaShiftItself:
            return cloneCopy("紫序本身不能多开克隆。",
                             "LilaShift itself cannot be cloned.")
        case .invalidCloneID:
            return cloneCopy("克隆包名不合法或与原包名相同，请换一个。",
                             "The clone identifier is invalid or identical to the original. Choose another.")
        case .invalidDisplayName:
            return cloneCopy("分身显示名不合法（为空、过长或含控制字符），请改短后重试。",
                             "The clone display name is invalid (empty, too long or control characters). Shorten it and retry.")
        case .noUsableMaterial:
            return cloneCopy("没有可用的签名材料：请先在签名中心保存证书与未过期的描述文件，再回来做多开克隆。",
                             "No usable signing material: save a certificate and unexpired profiles in the signing center first, then come back to clone.")
        case .originalSignableAsIs(let pattern):
            return cloneCopy("已保存的描述文件（\(pattern)）可以直接签原包，现有签名流程在这种情况下不会改包名，多开克隆暂时做不了；换一份不覆盖原包名的通配描述文件，或为克隆包名预先备好显式描述文件后再试。",
                             "A saved profile (\(pattern)) can already sign the original package as-is, and the current signing flow never renames in that case, so a clone cannot be made this way yet. Use a wildcard profile that does not cover the original identifier, or prepare an explicit profile for the clone identifier, then retry.")
        case .boundCertificateOnly:
            return cloneCopy("当前证书是绑定包名证书，只能签它绑定的那一个包名，做不了多开。请改用通配描述文件，或先为克隆包名备好显式描述文件。",
                             "This certificate is bound to a single bundle identifier and can only sign that one, so it cannot make clones. Use a wildcard profile instead, or prepare an explicit profile for the clone identifier first.")
        case .cloneIDNotCovered(let wildcards):
            return cloneCopy("克隆包名不在已保存通配描述文件的覆盖范围内（现有通配：\(wildcards.joined(separator: "、"))）。请把克隆包名改到通配前缀之下。",
                             "The clone identifier is outside every saved wildcard profile (wildcards: \(wildcards.joined(separator: ", "))). Move the clone identifier under a wildcard prefix.")
        case .componentsNotRenameable:
            return cloneCopy("这个包有组件不在原包名前缀下，无法整体改名，多开克隆做不了。",
                             "Some component of this package sits outside the original identifier's prefix and cannot be renamed with it, so it cannot be cloned.")
        case .cloneIDInstalled(let cloneID):
            return cloneCopy("包名 \(cloneID) 已经被另一个应用占用，换一个克隆包名，避免覆盖它。",
                             "The identifier \(cloneID) is already used by another app. Choose a different clone identifier so it is not replaced.")
        }
    }
}

enum AppClonePlanner {
    typealias Facts = SigningPolicy.ProfileMatchFacts

    /// Saved profiles that can actually sign right now:
    /// they contain the saved certificate and are unexpired
    /// (the same usability rule the signing center applies).
    static func usableProfiles(_ profiles: [Facts], now: Date) -> [Facts] {
        profiles.filter { $0.containsCertificate && $0.expiration > now }
    }

    /// Validates a user-chosen clone identifier against the
    /// saved material and the identifiers already taken, and
    /// builds the persistable plan. Pure: every input is a
    /// value, so the wiring tests can pin the decision table
    /// against this source.
    static func evaluate(originalID: String,
                         componentIDs: [String],
                         cloneID: String,
                         displayName: String,
                         profiles: [Facts],
                         installedIDs: Set<String>,
                         ownCloneIDs: Set<String>,
                         now: Date) -> Result<AppClonePlan, AppCloneBlock> {
        guard originalID != SigningPolicy.aurora else {
            return .failure(.lilaShiftItself)
        }
        let cloneID = cloneID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SigningPolicy.validID(cloneID), cloneID != originalID else {
            return .failure(.invalidCloneID)
        }
        do {
            try SigningEnhancements(displayName: displayName).validate()
        } catch {
            return .failure(.invalidDisplayName)
        }
        let usable = usableProfiles(profiles, now: now)
        guard !usable.isEmpty else { return .failure(.noUsableMaterial) }
        // The existing pipeline renames only a package that
        // cannot sign as-is; if a usable profile covers the
        // original identifier the rename target would be
        // ignored and the "clone" would overwrite the
        // original's identity. Refuse by name (see header).
        if let covering = usable.first(where: {
            SigningPolicy.matches(pattern: $0.identifier, id: originalID)
        }) {
            return .failure(.originalSignableAsIs(pattern: covering.identifier))
        }
        let covering = usable.filter {
            SigningPolicy.matches(pattern: $0.identifier, id: cloneID)
        }
        guard let cover = covering.max(by: { $0.expiration < $1.expiration }) else {
            let wildcards = usable
                .map(\.identifier)
                .filter { !SigningPolicy.isExplicitIdentifier($0) }
                .sorted()
            return .failure(wildcards.isEmpty
                ? .boundCertificateOnly
                : .cloneIDNotCovered(wildcards: wildcards))
        }
        guard let plan = SigningPolicy.renamePlan(
            mainID: originalID, componentIDs: componentIDs,
            profileIdentifier: cloneID) else {
            return .failure(.componentsNotRenameable)
        }
        if installedIDs.contains(cloneID), !ownCloneIDs.contains(cloneID) {
            return .failure(.cloneIDInstalled(cloneID))
        }
        return .success(AppClonePlan(
            originalID: originalID, cloneID: cloneID,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            componentMapping: plan.componentIDs,
            coveringProfilePattern: cover.identifier,
            createdAt: now, updatedAt: now))
    }

    /// The default clone identifier for a package: the first
    /// `original.cloneN` covered by a usable profile, else the
    /// first free identifier derived under a usable wildcard
    /// prefix (`<prefix><last component>.cloneN`). Nil when
    /// the original is already signable as-is (evaluate()
    /// refuses that shape) or nothing derivable is covered.
    static func suggestedCloneID(originalID: String,
                                 profiles: [Facts],
                                 takenIDs: Set<String>,
                                 now: Date) -> String? {
        let usable = usableProfiles(profiles, now: now)
        guard !usable.isEmpty else { return nil }
        guard !usable.contains(where: {
            SigningPolicy.matches(pattern: $0.identifier, id: originalID)
        }) else { return nil }
        func covered(_ candidate: String) -> Bool {
            usable.contains {
                SigningPolicy.matches(pattern: $0.identifier, id: candidate)
            }
        }
        for n in 1...99 {
            let candidate = "\(originalID).clone\(n)"
            if !takenIDs.contains(candidate), covered(candidate) {
                return candidate
            }
        }
        let lastComponent = originalID.split(separator: ".").last.map(String.init)
            ?? originalID
        let prefixes = usable.map(\.identifier)
            .filter { $0 != "*" && $0.hasSuffix(".*") }
            .sorted { $0.count > $1.count }
        for pattern in prefixes {
            let base = String(pattern.dropLast(1)) + lastComponent
            for n in 1...99 {
                let candidate = "\(base).clone\(n)"
                if !takenIDs.contains(candidate),
                   SigningPolicy.validID(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    /// Default distinguishing display name: the original name
    /// plus a clone marker carrying the clone number parsed
    /// from the identifier (`.clone2` -> 「·分身2」), so two
    /// clones of one app stay distinguishable on the home
    /// screen. Falls back to clone 1 when the identifier has
    /// no `.cloneN` suffix.
    static func defaultDisplayName(originalName: String, cloneID: String) -> String {
        var number = 1
        if let range = cloneID.range(of: ".clone", options: .backwards) {
            let digits = cloneID[range.upperBound...].prefix { $0.isNumber }
            if let parsed = Int(digits), parsed > 0 { number = parsed }
        }
        let base = originalName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = base.isEmpty ? cloneID : base
        let suffix = "·分身\(number)"
        let room = max(0, 60 - suffix.count)
        return String(name.prefix(room)) + suffix
    }

    /// WeChat carries an official, published ban risk for
    /// multi-open tools (see the research report, section 6);
    /// its clones get the extra confirmation warning. Other
    /// apps get the generic non-official-client note only —
    /// the report deliberately does not extrapolate Tencent's
    /// text to them.
    static func isWeChat(_ bundleID: String) -> Bool {
        bundleID == "com.tencent.xin" || bundleID.hasPrefix("com.tencent.xin.")
    }
}

/// On-disk store for clone plans (JSON, one file). Keyed by
/// (originalID, cloneID): re-cloning an updated original IPA
/// upserts the same plan instead of minting a new identifier,
/// which is what keeps the clone's data container across
/// updates — renewal and re-install always reuse the recorded
/// clone identifier, never a fresh one.
final class AppClonePlanStore: @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AppClone", isDirectory: true)
    }

    private var fileURL: URL { directory.appendingPathComponent("clone-plans.json") }

    func load() -> [AppClonePlan] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let plans = try? JSONDecoder().decode([AppClonePlan].self, from: data)
        else { return [] }
        return plans
    }

    func save(_ plans: [AppClonePlan]) {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(plans) else { return }
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Insert or refresh the plan for its (original, clone)
    /// pair, keeping the first creation date.
    func upsert(_ plan: AppClonePlan) {
        var plans = load()
        if let index = plans.firstIndex(where: {
            $0.originalID == plan.originalID && $0.cloneID == plan.cloneID
        }) {
            var updated = plan
            updated.createdAt = plans[index].createdAt
            plans[index] = updated
        } else {
            plans.append(plan)
        }
        save(plans)
    }

    func plans(originalID: String) -> [AppClonePlan] {
        load().filter { $0.originalID == originalID }
    }

    /// Clone identifiers this store minted for one original —
    /// the set evaluate() treats as "ours", so re-installing
    /// an existing clone reads as an update, not a conflict.
    func ownCloneIDs(originalID: String) -> Set<String> {
        Set(plans(originalID: originalID).map(\.cloneID))
    }

    func allCloneIDs() -> Set<String> {
        Set(load().map(\.cloneID))
    }
}
