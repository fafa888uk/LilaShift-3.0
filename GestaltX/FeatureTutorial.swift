// SPDX-License-Identifier: GPL-3.0-only
// Feature tutorials （功能旁教程）: every feature entry row carries a
// "?" button that opens a bottom sheet with the feature's tutorial —
// purpose, steps, expected result and troubleshooting — without
// leaving the app or navigating to the website.
//
// Content is bundled structured data (`FeatureTutorials.json`, one
// entry per feature id) so it works fully offline. The 122 counted
// features (44 presets + 72 tool pages + 6 common entries) are
// synced from the official site handbook (lilashift-site 6ea7889,
// 58000054) so app and website share one wording; the remaining
// entries cover in-app hub/alias rows the handbook does not count
// (dashboard hubs, beautify center, alias entries). Coverage is a
// registry invariant, not a convention: `LilaFeature.tutorialID` and
// `FeatureCatalogItem.tutorialID` are required fields, and the unit
// tests assert every catalog item and every registry feature (aliases
// included) resolves to a bundled tutorial with all four sections
// filled. A new feature without a tutorial fails the test suite and
// cannot ship （没教程不许上架）.
import SwiftUI

/// One feature tutorial. `id` is the feature id it belongs to (the
/// JSON dictionary key); the four sections are always present —
/// the coverage test rejects empty ones.
struct FeatureTutorial: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    /// 用途： what the feature does, and what it does not do.
    let purpose: String
    /// 操作步骤： ordered, one action per step.
    let steps: [String]
    /// 预期效果： what success looks like, including read-back.
    let expected: String
    /// 失败处理： what to check first, and how to restore.
    let troubleshooting: String

    var isComplete: Bool {
        !title.isEmpty && !purpose.isEmpty && !steps.isEmpty
            && steps.allSatisfy { !$0.isEmpty }
            && !expected.isEmpty && !troubleshooting.isEmpty
    }
}

enum FeatureTutorialCatalog {
    private struct File: Decodable {
        struct Entry: Decodable {
            let title: String
            let purpose: String
            let steps: [String]
            let expected: String
            let troubleshooting: String
        }
        let version: Int
        let tutorials: [String: Entry]
    }

    /// All bundled tutorials by feature id, decoded once. A missing
    /// or unreadable resource yields an empty catalog: the sheet then
    /// says so honestly and the coverage test fails loudly, instead
    /// of the app crashing on a data problem.
    static let all: [String: FeatureTutorial] = {
        guard let url = LilaResources.bundle.url(
                forResource: "FeatureTutorials", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data)
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: file.tutorials.map { id, entry in
            (id, FeatureTutorial(id: id, title: entry.title, purpose: entry.purpose,
                                 steps: entry.steps, expected: entry.expected,
                                 troubleshooting: entry.troubleshooting))
        })
    }()

    /// The tutorial for a feature id. Registry aliases resolve to
    /// their canonical feature first, so an old id still opens the
    /// right tutorial.
    static func tutorial(for featureID: String) -> FeatureTutorial? {
        all[featureID] ?? all[LilaFeatureRegistry.canonicalID(featureID)]
    }

    /// Every feature id that must carry a tutorial: the whole
    /// feature catalog (presets + pages) plus every registry
    /// feature (dashboard hubs, classic and Aurora-native entries,
    /// aliases included).
    static var requiredIDs: Set<String> {
        Set(FeatureCatalog.allItems.map(\.tutorialID))
            .union(LilaFeatureRegistry.all.map(\.tutorialID))
    }

    /// Required ids with no complete bundled tutorial, sorted for a
    /// stable test failure message. Must stay empty.
    static var missingIDs: [String] {
        requiredIDs.filter { tutorial(for: $0)?.isComplete != true }.sorted()
    }

    /// Bundled tutorials no feature points at any more. Must stay
    /// empty so removed features do not leave stale copy behind.
    static var orphanIDs: [String] {
        Set(all.keys).subtracting(requiredIDs).sorted()
    }
}

extension LilaFeature {
    var tutorial: FeatureTutorial? {
        FeatureTutorialCatalog.tutorial(for: tutorialID)
    }
}

extension FeatureCatalogItem {
    var tutorial: FeatureTutorial? {
        FeatureTutorialCatalog.tutorial(for: tutorialID)
    }
}

// MARK: - "?" button + bottom sheet

/// The "?" button shown inside the trailing edge of every feature
/// entry: overlaid in a card's top-trailing corner, beside a list
/// row inside its panel. It is never inside the navigation link
/// itself, so tapping it opens the tutorial sheet and can never
/// trigger (or block) navigation into the feature itself.
struct LilaTutorialButton: View {
    let featureID: String
    /// Feature display name, for the accessibility label.
    let title: String

    @State private var showingTutorial = false

    var body: some View {
        Button {
            showingTutorial = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.body.weight(.medium))
                .foregroundStyle(LilaColors.indigo)
                .frame(width: LilaSpacing.minTapTarget,
                       height: LilaSpacing.minTapTarget)
                .contentShape(Rectangle())
        }
        // Borderless so the button stays independently tappable
        // inside List rows that also contain a navigation link.
        .buttonStyle(.borderless)
        .accessibilityLabel(LilaCopy.localized("\(title)教程", "\(title) tutorial"))
        .accessibilityHint(LilaCopy.localized(
            "打开底部弹窗查看用途、步骤、预期效果和失败处理",
            "Opens a sheet with purpose, steps, expected result and troubleshooting"))
        .accessibilityIdentifier("feature-tutorial.\(featureID)")
        .sheet(isPresented: $showingTutorial) {
            LilaTutorialSheet(featureID: featureID, fallbackTitle: title)
        }
    }
}

/// Bottom-sheet tutorial: glass card sections on the Aurora page
/// background, long text scrolls, medium detent first with large
/// available. Content is the bundled Simplified Chinese tutorial.
struct LilaTutorialSheet: View {
    let featureID: String
    let fallbackTitle: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let tutorial = FeatureTutorialCatalog.tutorial(for: featureID) {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        section(title: LilaCopy.localized("用途", "Purpose"),
                                symbol: "target") {
                            Text(tutorial.purpose)
                        }
                        section(title: LilaCopy.localized("操作步骤", "Steps"),
                                symbol: "list.number") {
                            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                                ForEach(Array(tutorial.steps.enumerated()),
                                        id: \.offset) { index, step in
                                    HStack(alignment: .firstTextBaseline,
                                           spacing: LilaSpacing.small) {
                                        Text(verbatim: "\(index + 1).")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(LilaColors.indigo)
                                        Text(step)
                                            .frame(maxWidth: .infinity,
                                                   alignment: .leading)
                                    }
                                }
                            }
                        }
                        section(title: LilaCopy.localized("预期效果", "Expected Result"),
                                symbol: "checkmark.circle") {
                            Text(tutorial.expected)
                        }
                        section(title: LilaCopy.localized("失败处理", "If It Fails"),
                                symbol: "wrench.and.screwdriver") {
                            Text(tutorial.troubleshooting)
                        }
                    }
                    .padding(LilaSpacing.large)
                    .lilaContentWidth()
                } else {
                    // Unreachable while the coverage test passes; say
                    // so plainly instead of showing an empty sheet.
                    LilaEmptyState(
                        title: LilaCopy.localized("教程暂缺", "Tutorial Missing"),
                        message: LilaCopy.localized(
                            "这个功能还没有内置教程。可以先点功能行进入页面，按页面提示操作。",
                            "This feature has no bundled tutorial yet. Open the feature and follow its on-page guidance."),
                        systemImage: "questionmark.circle")
                        .padding(LilaSpacing.large)
                }
            }
            .lilaPageBackground()
            .navigationTitle(
                FeatureTutorialCatalog.tutorial(for: featureID)?.title ?? fallbackTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LilaCopy.localized("完成", "Done")) { dismiss() }
                        .accessibilityIdentifier("feature-tutorial.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func section<Content: View>(
        title: String, symbol: String, @ViewBuilder content: () -> Content
    ) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Label(title, systemImage: symbol)
                    .font(LilaTypography.sectionTitle)
                    .foregroundStyle(LilaColors.ink)
                content()
                    .font(LilaTypography.body)
                    .foregroundStyle(LilaColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
