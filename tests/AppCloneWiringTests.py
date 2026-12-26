# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for App Clone (roadmap batch 2 item 19).

Multi-open is built ONLY on the public call surface of the
existing signing machinery (SigningPolicy.renamePlan /
matches / validID, SigningCenter.installPending with a
renameTarget and a display-name SigningEnhancements); the
module lives in GestaltX/AppClone/ and must never grow a
second signing path, never promise detection evasion, and
never hide the inherent limits (no push, no shared data,
same-certificate renewal). These checks pin those facts so a
merge cannot silently drop them.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APPCLONE = ROOT / "GestaltX" / "AppClone"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def module_sources():
    return {p.name: p.read_text(encoding="utf-8")
            for p in sorted(APPCLONE.glob("*.swift"))}


class AppCloneWiringTests(unittest.TestCase):
    def test_module_files_exist(self):
        for name in ("AppClonePlan.swift", "AppCloneInspector.swift",
                     "AppCloneView.swift"):
            self.assertIn(name, module_sources())

    def test_plan_generation_reuses_engine_rename_plan(self):
        plan = module_sources()["AppClonePlan.swift"]
        # The mapping comes from the engine's own rename plan,
        # keyed by the user-chosen clone identifier — the
        # module never builds its own plist rewriting.
        self.assertIn("SigningPolicy.renamePlan(", plan)
        self.assertIn("profileIdentifier: cloneID", plan)
        self.assertIn("SigningPolicy.RenamePlan(", plan)
        # Coverage and identifier shape use the policy's own
        # judges, not re-implementations.
        self.assertIn("SigningPolicy.matches(pattern:", plan)
        self.assertIn("SigningPolicy.validID(cloneID)", plan)
        self.assertIn("SigningPolicy.isExplicitIdentifier($0)", plan)
        # Usability is the signing center's rule: contains the
        # certificate and unexpired.
        self.assertIn("$0.containsCertificate && $0.expiration > now", plan)

    def test_entry_interceptions_are_named(self):
        plan = module_sources()["AppClonePlan.swift"]
        for case in ("case lilaShiftItself", "case invalidCloneID",
                     "case invalidDisplayName", "case noUsableMaterial",
                     "case originalSignableAsIs(pattern: String)",
                     "case boundCertificateOnly",
                     "case cloneIDNotCovered(wildcards: [String])",
                     "case componentsNotRenameable",
                     "case cloneIDInstalled(String)"):
            self.assertIn(case, plan, case)
        # Bound-identifier certificates are refused at entry
        # with the reason and the way out, per the MVP.
        self.assertIn("绑定包名证书", plan)
        self.assertIn("通配描述文件", plan)
        # The as-is-signable refusal documents WHY: the worker
        # only renames a package that cannot sign as-is, so a
        # full-wildcard material would silently skip the
        # rename; the module refuses instead of installing an
        # un-renamed copy.
        self.assertIn("originalSignableAsIs", plan)
        self.assertIn("cannot sign as-is", plan)
        # A conflict is only a conflict when the occupant is
        # not this original's own earlier clone.
        self.assertIn("!ownCloneIDs.contains(cloneID)", plan)

    def test_clone_id_suggestion_shapes(self):
        plan = module_sources()["AppClonePlan.swift"]
        self.assertIn('"\(originalID).clone\(n)"', plan)
        # Wildcard-prefix derivation for prefix wildcards that
        # do not cover original.cloneN.
        self.assertIn('String(pattern.dropLast(1)) + lastComponent', plan)
        self.assertIn('"\(base).clone\(n)"', plan)
        # No suggestion when the original already signs as-is.
        suggestion = plan[plan.index("static func suggestedCloneID"):]
        suggestion = suggestion[:suggestion.index("static func defaultDisplayName")]
        self.assertIn("SigningPolicy.matches(pattern: $0.identifier, id: originalID)",
                      suggestion)

    def test_display_name_differentiation(self):
        plan = module_sources()["AppClonePlan.swift"]
        # The distinguishing name carries the clone number.
        self.assertIn('"·分身\\(number)"', plan)
        self.assertIn('cloneID.range(of: ".clone", options: .backwards)', plan)
        view = module_sources()["AppCloneView.swift"]
        # It reaches the bundle through the existing
        # enhancements channel of the install call.
        self.assertIn("SigningEnhancements(displayName: plan.displayName)", view)

    def test_plan_persistence_for_resign(self):
        plan = module_sources()["AppClonePlan.swift"]
        self.assertIn("clone-plans.json", plan)
        self.assertIn("func upsert(_ plan: AppClonePlan)", plan)
        # Re-cloning an update keeps the first creation date
        # and the same (original, clone) pair.
        self.assertIn("updated.createdAt = plans[index].createdAt", plan)
        self.assertIn("func ownCloneIDs(originalID: String) -> Set<String>", plan)
        view = module_sources()["AppCloneView.swift"]
        # The plan is saved only after a verified install,
        # never on intent.
        install = view[view.index("private func installClone()"):]
        self.assertLess(install.index("await center.installPending"),
                        install.index("store.upsert(plan)"))
        self.assertIn("if ok {", install)

    def test_install_goes_through_signing_center_calls_only(self):
        view = module_sources()["AppCloneView.swift"]
        self.assertIn("@ObservedObject private var center = SigningCenter.shared",
                      view)
        self.assertIn("await center.importIPA(url)", view)
        self.assertIn("await center.installPending(", view)
        self.assertIn("renameTarget: plan.cloneID", view)
        joined = "\n".join(module_sources().values())
        # No second signing/install path may grow here: the
        # module never instantiates the worker, the bundle
        # signer or the install pipeline to install.
        self.assertNotIn("SigningWorker(", joined)
        self.assertNotIn("BundleSigner.sign", joined)
        self.assertNotIn("DVTInstallPipeline(", joined)
        self.assertNotIn("signAndInstall(", joined)

    def test_device_conflict_check_is_honest(self):
        view = module_sources()["AppCloneView.swift"]
        self.assertIn("lookupInstalledApp(bundleID: target)", view)
        self.assertIn("DVTFFITransport(pairingStore: DVTPairingStore())", view)
        # An unreachable device is an unknown result, never a
        # pass.
        self.assertIn("case notRun, running, free, occupied, unavailable", view)
        self.assertIn("deviceCheck = .unavailable", view)
        self.assertIn("结论未知", view)

    def test_confirmation_copy_states_limits_and_wechat_risk(self):
        view = module_sources()["AppCloneView.swift"]
        for needle in ("收不到远程推送", "数据完全独立", "内购、苹果登录、通用链接不可用",
                       "不能通过 App Store 更新", "同一张证书",
                       "换证书重签会丢克隆体的数据与登录状态"):
            self.assertIn(needle, view, needle)
        # The WeChat warning is gated on the package actually
        # being WeChat and states the official-rules ban risk,
        # up to permanent ban, with the small-account advice.
        self.assertIn("AppClonePlanner.isWeChat(package.bundleID)", view)
        for needle in ("《微信个人账号使用规范》", "明文禁止", "永久封号", "小号"):
            self.assertIn(needle, view, needle)
        plan = module_sources()["AppClonePlan.swift"]
        self.assertIn('bundleID == "com.tencent.xin"', plan)
        # Installing requires the explicit confirmation.
        self.assertIn("confirmedRisk", view)
        self.assertIn("我已了解以上风险与限制", view)

    def test_no_evasion_promises_no_livecontainer(self):
        joined = "\n".join(module_sources().values())
        for banned in ("防封", "防检测", "防封号", "不会被检测",
                       "绕过检测", "LiveContainer"):
            self.assertNotIn(banned, joined, banned)

    def test_inspector_mirrors_worker_component_rule(self):
        inspector = module_sources()["AppCloneInspector.swift"]
        # Same enumeration the worker applies at sign time:
        # nested .app/.appex Info.plists, valid identifiers,
        # de-duplicated, main first, capped at 12.
        for needle in ('parts[0] == "Payload"', 'hasSuffix(".app")',
                       'hasSuffix(".appex")', '"CFBundleIdentifier"',
                       "SigningPolicy.validID(identifier)",
                       "componentIDs.count >= 12"):
            self.assertIn(needle, inspector, needle)

    def test_route_and_registry_wiring(self):
        self.assertIn("beautify, appClone", read("GestaltX/AuroraDestination.swift"))
        self.assertIn('case .appClone: "appClone"',
                      read("GestaltX/AuroraDestination.swift"))
        self.assertIn('"page.appClone": return .appClone',
                      read("GestaltX/AuroraDestination.swift"))
        self.assertIn("AppCloneView()",
                      read("GestaltX/AuroraClassicPageHost.swift"))
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        self.assertIn('id: "page.appClone"', registry)
        self.assertIn('routeID: "aurora:appClone"', registry)
        self.assertIn('"page.appClone": return [', registry)
        self.assertIn("多开克隆", registry)


if __name__ == "__main__":
    unittest.main()
