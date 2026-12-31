// SPDX-License-Identifier: GPL-3.0-only
// Unified feature card view (LilaShift 5.1.2 stage 4, task book
// §5) — one card shape for every feature, rendering the eleven
// facts from `FeatureCardDetail`.
//
// The card is the EXPANDED detail under a catalog row: the row
// itself already shows the name, and the card shows the status
// and risk badges plus the fact rows. Expansion is owned by the
// caller (the catalog browser's `expandedID`), so the card holds
// no navigation of its own except the write-flow links below.
//
// Text wraps at large Dynamic Type sizes, and every badge carries
// an accessibility label so VoiceOver reads the state, not just
// the colour. The card has no animation of its own; the caller's
// expand/collapse follows Reduce Motion.
//
// For system-write features the card shows the real write flow:
// the Confirm Changes page shows the diff, backs up before
// writing, asks for confirmation and verifies after writing,
// and the Backups page is the restore entry. Both are real
// navigation links; the card never shows a success animation
// without a write result.
import SwiftUI

/// The unified feature card: status and risk badges, the fact
/// rows, and — for system-write features — the write-flow row.
/// `detail` is the pure model; the view only renders it.
struct FeatureCardView: View {
    let detail: FeatureCardDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                GlassStatusBadge(text: detail.status.title, tint: detail.status.tint)
                    .accessibilityLabel(detail.status.title)
                if let risk = detail.riskLevel {
                    Text(riskTitle(risk))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(riskColor(risk))
                        .accessibilityLabel(L("Risk level") + ": " + riskTitle(risk))
                }
                Spacer(minLength: 4)
            }
            Rectangle().fill(NativeDesign.hairline).frame(height: 0.5)
            factRow(label: L("What it does"), value: detail.purpose)
            factRow(label: L("What it changes"), value: detail.changes)
            factRow(label: L("Device requirements"), value: detail.deviceRequirements)
            factRow(label: L("System requirements"), value: detail.systemRequirements)
            factRow(label: L("Modifies the system"),
                    value: detail.modifiesSystem ? L("Yes") : L("No"))
            factRow(label: L("Preview only"),
                    value: detail.previewOnly ? L("Yes") : L("No"))
            factRow(label: L("Needs restart"), value: restartText)
            factRow(label: L("Risk level"), value: riskText)
            factRow(label: L("How to recover"), value: detail.recovery)
            factRow(label: L("Verification status"), value: detail.status.title)
            if let note = detail.statusNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Rectangle().fill(NativeDesign.hairline).frame(height: 0.5)
            // Item 9: the capability annotation — availability
            // badge, recommendation with its reason, the
            // prerequisites with their real states, and the
            // evidence line. Undetermined annotations show their
            // static note instead of a verdict.
            FeatureCapabilityAnnotationSection(annotation: detail.capabilityAnnotation)
            if detail.modifiesSystem {
                writeFlowRow
            }
        }
    }

    /// The write-flow row for system-write features: the real flow
    /// (diff, backup, confirmation, verification on the Confirm
    /// Changes page) plus the real restore entry (the Backups
    /// page). Both halves are an existing string and a real
    /// navigation link — nothing here is a claim without a page
    /// behind it.
    private var writeFlowRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Check which settings this will update."))
                .font(.caption)
                .foregroundStyle(.secondary)
            NavigationLink(value: DashboardV3Destination.restore) {
                HStack(spacing: 8) {
                    Label(L("Backup & Restore"), systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(NativeDesign.ink3)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(LilaRowPressStyle())
        }
    }

    private var restartText: String {
        switch detail.needsRestart {
        case true: return L("Yes")
        case false: return L("No")
        case nil: return L("Unknown")
        }
    }

    private var riskText: String {
        guard let risk = detail.riskLevel else { return L("Unknown") }
        if let reason = detail.riskReason {
            return riskTitle(risk) + " — " + reason
        }
        return riskTitle(risk)
    }

    private func factRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativeDesign.ink2)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(NativeDesign.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func riskTitle(_ risk: CapabilityRiskLevel) -> String {
        switch risk {
        case .low: return L("Low")
        case .medium: return L("Medium")
        case .high: return L("High")
        }
    }

    private func riskColor(_ risk: CapabilityRiskLevel) -> Color {
        switch risk {
        case .low: return GlassTokens.successColor
        case .medium: return GlassTokens.warningColor
        case .high: return GlassTokens.dangerColor
        }
    }
}
