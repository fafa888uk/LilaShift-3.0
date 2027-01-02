// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelSessionCapabilityBridge.swift
//  LilaShift
//
//  The bridge from the kernel channel's gate state into the
//  CapabilityGate vocabulary, so the catalog and the lab page
//  can never disagree about why the channel is off.
//
//  This lives with the gate layer, in the app target only:
//  CapabilityVerdict and its state vocabulary are defined by
//  that layer (CapabilityGate.swift) and adjudicate the app's
//  verdict inputs, while KernelSession itself is shared with
//  the standalone lab app target, which carries no gate layer
//  and presents the gate state directly. Only the translation
//  into gate vocabulary sits here; the session's own behaviour
//  is unchanged.
//

import Foundation

extension KernelSession {
    /// The CapabilityGate vocabulary for this channel, so the
    /// catalog and the lab page can never disagree about why the
    /// channel is off.
    func capabilityVerdict() -> CapabilityVerdict {
        switch gateState {
        case .supported(let profile):
            let profileEvidence: String
            if let profile {
                profileEvidence = profile.grade == .verified
                    ? "recorded pair, hardware-verified"
                    : "recorded pair, measured downstream; not hardware-verified on this backend"
            } else {
                profileEvidence = "device/build pair not recorded — untested"
            }
            return CapabilityVerdict(
                featureID: KernelChannelFeature.id,
                state: .available,
                evidence: ["system version inside the iOS 27.0–27.2.1 supported range",
                           profileEvidence])
        case .unsupported(let reason):
            return CapabilityVerdict(
                featureID: KernelChannelFeature.id,
                state: .blocked(reason: reason),
                evidence: [reason])
        case .channelClosed:
            return CapabilityVerdict(
                featureID: KernelChannelFeature.id,
                state: .needsPrerequisite(.enableExperimentalChannel),
                evidence: ["system version inside the supported range; experimental channel not enabled"])
        }
    }
}
