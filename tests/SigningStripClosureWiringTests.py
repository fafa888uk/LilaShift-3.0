# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the strip-closure explanation,
the keep-original-identifier default, wildcard full signing
and the pre-signing plan summary.

Background: with a single-ID profile and rename unconfirmed,
the main app evaluates .wrongIdentifier under the original
identifier, so the strip path closes by design (the main app
must be signable first) — but the page said nothing about
why, and the strip section was simply absent. The closure
helper now names the closing guard and the page states it in
place, with the rename opt-in pointed to when that is what
opens the path. Rename itself is opt-in now: the original
identifier is the default, and a usable wildcard profile is
surfaced as 通配全量签 with a plan summary that states,
before anything runs, whether the identifier changes, to
what, and whether extensions are kept or stripped.

Legacy records without a component inventory are the second
silent case, by a different mechanism: evaluate returns no
checks for them at all, so the strip section never renders
and only the checklist's legacy branch is reachable. Its
copy now names the strip consequence explicitly and offers
the one-tap re-import that rebuilds the inventory and the
extension type table. (A missing extension type table alone
never closed the path — with no table the tunnel check
passes — so nothing is pinned in that direction.)
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")


class StripClosureHelperTests(unittest.TestCase):
    def test_closure_helper_names_each_closing_guard(self):
        self.assertIn("enum StripClosure: Equatable, Sendable", CENTER)
        self.assertIn("case mainNotSignable(Status)", CENTER)
        self.assertIn("case unstrippableBlocker(id: String, status: Status)", CENTER)
        self.assertIn("case tunnelBlocker(id: String)", CENTER)
        self.assertIn("static func stripClosure(checks: [Self], pending: PendingImport,",
                      CENTER)

    def test_closure_walks_the_same_conditions_as_the_helper(self):
        body = CENTER.split("static func stripClosure")[1].split("\n    }\n")[0]
        # Main signable first, then strippable statuses, then
        # the tunnel ban — the same order strippableComponents
        # applies, so the named reason is the real first cause.
        self.assertIn("main.status == .matched || main.status == .deviceUnknown", body)
        self.assertIn("strippableStatuses.contains(row.status)", body)
        self.assertIn("extensionPointIsTunnel(extensionPoints?[row.id])", body)
        # Nothing blocking means nothing to explain.
        self.assertIn("guard !blockers.isEmpty else { return nil }", body)

    def test_decision_stays_with_strippable_components(self):
        # The blocker lift in manualInstallBlocker still keys
        # on strippableComponents, not on the closure helper.
        self.assertIn("Set(stripComponentIDs) == Set(SigningComponentCheck.strippableComponents(",
                      CENTER)


class StripClosureViewTests(unittest.TestCase):
    def test_view_renders_the_closure_reason_in_place(self):
        self.assertIn("SigningComponentCheck.stripClosure(", VIEW)
        self.assertIn("signing-strip-closure", VIEW)
        self.assertIn("为什么不能剥离", VIEW)

    def test_main_identifier_closure_points_at_the_rename_opt_in(self):
        # The single-ID case: the notice must name the bound
        # identifier and the switch that opens the path.
        self.assertIn("打开上方「改包名重签」后，回到这里即可剥离不匹配的扩展", VIEW)
        self.assertIn("confirmedRenameTarget == nil, let target = renameTarget", VIEW)

    def test_legacy_record_without_inventory_offers_reimport(self):
        self.assertIn("signing-reimport-ipa", VIEW)
        self.assertIn("重新导入原 IPA", VIEW)
        self.assertIn("Button(signCopy(\"重新导入原 IPA\"", VIEW)

    def test_legacy_reason_names_the_missing_strip_entry(self):
        # An inventory-less legacy record is the other silent
        # case, by a different mechanism: evaluate returns no
        # checks at all, so the strip section (rendered only
        # inside the non-empty-checks branch) is unreachable.
        # The legacy branch is the only strip-related surface
        # such a record can reach, so its copy must name the
        # strip consequence explicitly — not just the missing
        # preflight — and the re-import that rebuilds both the
        # inventory and the extension type table.
        region = VIEW.split("pending.componentIDs == nil")[1]
        region = region.split("signing-reimport-ipa")[0]
        self.assertIn("扩展剥离", region)
        self.assertIn("剥离入口不会出现", region)
        self.assertIn("重建组件清单与扩展类型表", region)


class KeepOriginalIdentifierTests(unittest.TestCase):
    def test_rename_defaults_off(self):
        self.assertIn("@State private var renameEnabled = false", VIEW)
        self.assertNotIn("@State private var renameEnabled = true", VIEW)

    def test_new_import_resets_to_keeping_the_original(self):
        reset = VIEW.split("onChange(of: center.overview.pendingImport)")[1]
        reset = reset.split("enhanceDraft = SigningEnhanceDraft()")[0]
        self.assertIn("renameEnabled = false", reset)
        self.assertNotIn("renameEnabled = true", reset)


class WildcardFullSigningTests(unittest.TestCase):
    def test_overview_recognises_a_covering_wildcard(self):
        self.assertIn("func wildcardSigningPattern(for pending: PendingImport,",
                      CENTER)
        body = CENTER.split("func wildcardSigningPattern")[1].split("\n    }\n")[0]
        # Only a usable (cert-bearing, unexpired), non-explicit
        # pattern that matches the main identifier qualifies.
        self.assertIn("!SigningPolicy.isExplicitIdentifier($0.facts.identifier)", body)
        self.assertIn("SigningPolicy.matches(pattern: $0.facts.identifier, id: pending.bundleID)",
                      body)
        self.assertIn("$0.facts.containsCertificate && $0.facts.expiration > now", body)

    def test_view_announces_wildcard_full_signing(self):
        self.assertIn("signing-wildcard-full", VIEW)
        self.assertIn("通配全量签", VIEW)
        self.assertIn("按原包名签名，扩展按通配自动匹配，权限按描述文件全量写入", VIEW)


class PlanSummaryTests(unittest.TestCase):
    def test_summary_is_rendered_before_signing(self):
        self.assertIn("signingPlanSummary(pending)", VIEW)
        self.assertIn("signing-plan-summary", VIEW)
        self.assertIn("本次签名", VIEW)

    def test_summary_states_identifier_and_extension_fates(self):
        body = VIEW.split("private func signingPlanSummary")[1]
        body = body.split("accessibilityIdentifier(\"signing-plan-summary\")")[0]
        self.assertIn("包名：改为", body)
        self.assertIn("包名：保留原包名", body)
        self.assertIn("通配全量签", body)
        self.assertIn("扩展：全部保留", body)
        self.assertIn("扩展：将剥离", body)
        self.assertIn("当前无法剥离（原因见上方清单）", body)


if __name__ == "__main__":
    unittest.main()
