// SPDX-License-Identifier: GPL-3.0-only
//
//  GestaltBootSafetyPolicy.swift
//  Line I1 / T-06: MobileGestalt boot-safety classification gate.
//
//  Ported from 3106 v3.2.14 (QuinnTangO/3106, GPL-3.0),
//  helpers/GestaltBootSafetyPolicy.swift: every MG key is
//  classified as identity / bootCapability / runtime; identity
//  keys are never written by the apply path, a boot capability
//  may be turned OFF freely but may only be newly turned ON when
//  the exact machine is in the verified matrix, and runtime keys
//  keep their previous behaviour. Fail-closed: an unknown
//  capability or machine never gets a new capability enabled.
//  Key literals, the classification sets and the verified matrix
//  are upstream's; the commit bridge is LilaShift's own. See
//  Licenses/ThirdPartyNotices.txt.
//
//  LilaShift bridge note: `Capability.all` is this app's own
//  reviewed preset catalog (each entry carries its own caution
//  copy and device checks elsewhere in the apply flow). A boot
//  capability that a catalog preset deliberately stages is
//  treated as reviewed for that preset's keys; the gate's bite
//  is on every OTHER newly-enabled boot capability — the field
//  editor, custom keys and imported patches — which is the
//  white-apple vector this gate exists to close. Turning a
//  capability OFF is always allowed, so recovery is never
//  blocked by the gate.

import Foundation

enum GestaltBootKeyClass: String, Equatable, Sendable {
    case runtime
    case bootCapability
    case identity
}

enum GestaltBootDenyReason: String, Equatable, Sendable {
    case identityKey
    case unverifiedCapability
}

enum GestaltBootDecision: Equatable, Sendable {
    case allow
    case deny(GestaltBootDenyReason)
}

enum GestaltBootSafetyPolicy {
    enum IdentityKey {
        static let artwork = "oPeik/9e8lQWMszEjbPzng"
        static let productType = "h9jDsbgj7xIVeIQ8S3/X3Q"
        static let boardConfig = "oYicEKzVTz4/CxxE05pEgQ"
        static let cpuType = "5pYKlGnYYBzGvAlIU8RjEQ"
        static let modelNumber = "97JDvERpVwO+GHtthIh7hA"

        static let all: Set<String> = [
            artwork, productType, boardConfig, cpuType, modelNumber,
        ]

        /// The subset that changes what hardware the system
        /// boots as. `modelNumber` is regulatory metadata and
        /// stays on the region path, as upstream has it.
        static let bootCritical: Set<String> = [
            artwork, productType, boardConfig, cpuType,
        ]
    }

    enum CapabilityKey {
        static let dynamicIsland = "YlEtTtHlNesRBMal1CqRaA"
        static let aod = "2OOJf1VhaM7NxfRok3HbWQ"
        static let aodTime = "j8/Omm6s1lsmTDFsXjsBfA"
        static let aodVibrancy = "ykpu7qyhqFweVMKtxNylWA"
        static let aodHighLuminance = "7brdL5xrEUWnlF9C0kdg5A"
        static let aodFlipbook = "aoJSd/MXk7M40NgXTM6x+g"
        static let aodFlipbookCount = "qqrspu7CpuPdZwSDxNY+Fg"
        static let liquidGlassLowPower = "SAGvsp6O6kAQ4fEfDJpC4Q"
        static let bootChime = "QHxt+hGLaBPbQJbXiUJX3w"
        static let chargeLimit = "37NVydb//GP/GrhuTN+exg"
        static let stageManager = "qeaj75wk3HF4DwQ8qbIi7g"
        static let ipadApps = "9MZ5AdH43csAUajl/dU+IQ"
        static let displayPort = "CoWnN4xo783YGn4wLrUatA"
        static let appIntelligence = "A62OafQ85EJAiiqKn4agtg"
        static let audioIntelligence = "rb2tKZxlj0Gm2tBmUQSLqQ"
        static let photosCleanUp = "XNCjqOupLM/S8fNyxRNQTA"
        static let handwritingSynthesis = "YgYIIViDt1kgzyIsIV61vA"
        static let personalTranslator = "M1n2sAqf33NAOgZRGxQYBA"
        static let siriHub = "waGD2UTpntjbDXD1r3oALQ"
        static let onDeviceSiri = "O/7gbXWA5X2IRPVtDRU+bw"
        static let modelPruning = "m4xs4mhvxnAopYrApoLDMw"
        static let alwaysListening = "TusANsf9Lfe3P/9fIXXSrQ"
        static let siriOnDevice = "K/R1GfGfCkXvEhaPS2Vrng"
        static let internalInstall = "EqrsVvjcYDdxHBiQmGhAWw"
        static let internalBuild = "LBJfwOEzExRxzlAnSuI7eg"
        static let internalSettings = "Oji6HRoPi7rH7HPdWVakuw"
        static let srd = "XYlJKKkj2hztRP1NWWnhlw"

        static let all: Set<String> = [
            dynamicIsland,
            aod, aodTime, aodVibrancy, aodHighLuminance, aodFlipbook, aodFlipbookCount,
            liquidGlassLowPower,
            bootChime, chargeLimit,
            stageManager, ipadApps, displayPort,
            appIntelligence, audioIntelligence, photosCleanUp,
            handwritingSynthesis, personalTranslator,
            siriHub, onDeviceSiri, modelPruning, alwaysListening, siriOnDevice,
            internalInstall, internalBuild, internalSettings, srd,
        ]
    }

    static func classify(_ key: String) -> GestaltBootKeyClass {
        if IdentityKey.bootCritical.contains(key) { return .identity }
        if CapabilityKey.all.contains(key) { return .bootCapability }
        return .runtime
    }

    /// Decision for a boolean capability toggle. Turning OFF is
    /// always allowed; an ON value is kept only when the
    /// capability is verified for this exact machine and OS —
    /// a dirty `currentValue == true` is never proof of native
    /// support.
    static func decide(key: String, machine: String, osMajor: Int,
                       currentValue: Bool?, requested: Bool) -> GestaltBootDecision {
        switch classify(key) {
        case .identity:
            return .deny(.identityKey)
        case .runtime:
            return .allow
        case .bootCapability:
            if !requested { return .allow }
            return isVerifiedCapability(key, machine: machine, osMajor: osMajor)
                ? .allow : .deny(.unverifiedCapability)
        }
    }

    /// Decision for a non-boolean value write: identity keys are
    /// never writable and capability slots are boolean-only.
    static func decideValueWrite(key: String) -> GestaltBootDecision {
        switch classify(key) {
        case .identity: return .deny(.identityKey)
        case .bootCapability: return .deny(.unverifiedCapability)
        case .runtime: return .allow
        }
    }

    // MARK: - Verified capability matrix (upstream, conservative)

    private static let aodMachines: Set<String> = [
        "iPhone15,2", "iPhone15,3",
        "iPhone16,1", "iPhone16,2",
        "iPhone17,1", "iPhone17,2",
        "iPhone18,1", "iPhone18,2",
        "iPhone18,4",
    ]

    private static let aiMachines: Set<String> = [
        "iPhone16,1", "iPhone16,2",
        "iPhone17,1", "iPhone17,2",
        "iPhone17,3", "iPhone17,4",
        "iPhone17,5",
        "iPhone18,1", "iPhone18,2",
        "iPhone18,3", "iPhone18,4",
        "iPhone18,5",
        "iPad16,3", "iPad16,4",
    ]

    private static let aiKeys: Set<String> = [
        CapabilityKey.appIntelligence, CapabilityKey.audioIntelligence,
        CapabilityKey.photosCleanUp, CapabilityKey.handwritingSynthesis,
        CapabilityKey.personalTranslator, CapabilityKey.siriHub,
        CapabilityKey.onDeviceSiri, CapabilityKey.modelPruning,
        CapabilityKey.alwaysListening, CapabilityKey.siriOnDevice,
    ]

    private static let aodKeys: Set<String> = [
        CapabilityKey.aod, CapabilityKey.aodTime, CapabilityKey.aodVibrancy,
        CapabilityKey.aodHighLuminance, CapabilityKey.aodFlipbook,
        CapabilityKey.aodFlipbookCount,
    ]

    static func isVerifiedCapability(_ key: String, machine: String, osMajor: Int) -> Bool {
        let family = machineFamily(machine)
        let isPhone = machine.hasPrefix("iPhone")
        let isPad = machine.hasPrefix("iPad")

        if key == CapabilityKey.dynamicIsland {
            return isPhone && (family ?? 0) >= 15
        }
        if aodKeys.contains(key) {
            return aodMachines.contains(machine)
        }
        if key == CapabilityKey.liquidGlassLowPower {
            return false
        }
        if aiKeys.contains(key) {
            return aiMachines.contains(machine) && osMajor >= 18
        }
        if key == CapabilityKey.stageManager {
            return isPad && (family ?? 0) >= 13
        }
        if key == CapabilityKey.chargeLimit {
            if !isPhone { return false }
            guard let family else { return false }
            if family >= 16 { return true }
            return machine == "iPhone15,4" || machine == "iPhone15,5"
        }
        // Boot chime, iPad-apps class switching, external display
        // and the internal/developer flags stay fail-closed.
        return false
    }

    private static func machineFamily(_ machine: String) -> Int? {
        var digits = ""
        var seenDigit = false
        for character in machine {
            if character.isNumber {
                seenDigit = true
                digits.append(character)
            } else if seenDigit {
                break
            }
        }
        return Int(digits)
    }

    // MARK: - Commit bridge

    /// Keys staged by LilaShift's own reviewed capability
    /// catalog; see the bridge note in the file header.
    static var reviewedCatalogKeys: Set<String> {
        Set(Capability.all.flatMap { $0.keys })
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    /// Validates a staged device commit against the gate.
    /// Throws `GestaltFailure` naming the first refused key.
    /// Only CacheExtra changes are judged here; CacheData slot
    /// changes keep their existing layout gate
    /// (DeviceCacheOptions) and identity changes keep the
    /// existing identity gate.
    static func validateCommit(from original: GestaltDocument,
                               to edited: GestaltDocument) throws {
        let machine = original.extra[GestaltKeys.productType] as? String ?? ""
        let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let reviewed = reviewedCatalogKeys
        for key in Set(original.extra.keys).union(edited.extra.keys) {
            let before = boolValue(original.extra[key])
            let after = boolValue(edited.extra[key])
            guard before != after else { continue }
            switch classify(key) {
            case .identity:
                // Handled by identityPreservedForCommit; the
                // policy classification is asserted in tests.
                continue
            case .runtime:
                continue
            case .bootCapability:
                guard after == true, before != true else { continue }
                if reviewed.contains(key) { continue }
                if case .deny(let reason) = decide(
                    key: key, machine: machine, osMajor: osMajor,
                    currentValue: before, requested: true) {
                    throw GestaltFailure(String(
                        format: L("Boot-safety gate refused key %@: %@"),
                        key, reason.rawValue))
                }
            }
        }
    }
}
