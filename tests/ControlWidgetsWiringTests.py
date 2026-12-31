# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Control Center controls line
(Facet v0.2.6 / Samae S-30 gap: the LilaShiftWidgets extension).

Pins:
- the hand-maintained project carries a third app-extension
  target, LilaShiftWidgets, shaped like the existing
  GestaltXShare / LilaShiftPacketTunnel targets (own Info.plist
  and entitlements, embedded by the app target, target
  dependency, WIDGET_EXTENSION compilation condition);
- the extension compiles the shared BadgeIntents plus the
  app's own BadgeStore / Hotd0g / Hotd0gShim / GXHotd0gAccess
  sources — the write path is reused, not re-implemented;
- the three ControlWidget kinds and their intents exist, and
  the respring request crosses processes through the
  RespringBridge App Group flag consumed by AuroraRootView;
- the four intents are registered in the app's single
  AppShortcutsProvider without exceeding the system limit;
- the packaging chain (unsigned / ad-hoc verifiers and
  scripts, Codemagic, SigningPolicy, OTA variant classifier)
  knows the widgets component in both Free and Full shapes;
- the Facet GPL-3.0 transplant is registered in both notice
  files, which stay byte-identical.
"""
import plistlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "GestaltX.xcodeproj" / "project.pbxproj"
WIDGETS = ROOT / "LilaShiftWidgets"


def read(path):
    return path.read_text(encoding="utf-8")


class ProjectTargetTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.project = read(PROJECT)

    def test_widgets_target_definition(self):
        project = self.project
        self.assertIn("name = LilaShiftWidgets;", project)
        self.assertIn("productName = LilaShiftWidgets;", project)
        target = re.search(
            r"C62000000000000000000025 /\* LilaShiftWidgets \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertIsNotNone(target)
        self.assertIn('productType = "com.apple.product-type.app-extension";',
                      target.group(1))

    def test_widgets_build_settings_mirror_existing_extensions(self):
        project = self.project
        for needle in (
            "PRODUCT_BUNDLE_IDENTIFIER = com.fafa.lilashift.aurora.Widgets;",
            "PRODUCT_NAME = LilaShiftWidgets;",
            "CODE_SIGN_ENTITLEMENTS = LilaShiftWidgets/LilaShiftWidgets.entitlements;",
            "INFOPLIST_FILE = LilaShiftWidgets/Info.plist;",
            'SWIFT_OBJC_BRIDGING_HEADER = "LilaShiftWidgets/LilaShiftWidgets-Bridging-Header.h";',
            'SWIFT_ACTIVE_COMPILATION_CONDITIONS = "$(inherited) WIDGET_EXTENSION";',
            "APPLICATION_EXTENSION_API_ONLY = YES;",
            "SKIP_INSTALL = YES;",
        ):
            self.assertIn(needle, project)

    def test_widgets_embedded_and_depended_on(self):
        project = self.project
        phase = re.search(
            r'isa = PBXCopyFilesBuildPhase;\s*buildActionMask = \d+;\s*'
            r'dstPath = "";\s*dstSubfolderSpec = 13;\s*files = \((.*?)\);',
            project, re.S)
        self.assertIsNotNone(phase)
        self.assertIn("C62000000000000000000019", phase.group(1))
        # GestaltX target dependency on the widgets target.
        self.assertIn(
            "C62000000000000000000027 = {isa = PBXTargetDependency; "
            "target = C62000000000000000000025; "
            "targetProxy = C62000000000000000000026; };", project)
        gestalt = re.search(
            r"3657C2D8303730E800908AE2 /\* GestaltX \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertIn("C62000000000000000000027", gestalt.group(1))
        # Project target list includes the widgets target.
        self.assertIn("C62000000000000000000025 /* LilaShiftWidgets */,",
                      project)

    def test_widgets_sources_reuse_existing_write_path(self):
        project = self.project
        sources = re.search(
            r"C62000000000000000000022 /\* Sources \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertIsNotNone(sources)
        for build_file in (
            "C62000000000000000000011",  # LilaShiftWidgets.swift
            "C62000000000000000000012",  # WidgetSupport.swift
            "C62000000000000000000013",  # BadgeIntents.swift
            "C62000000000000000000014",  # BadgeStore.swift
            "C62000000000000000000015",  # Hotd0g.swift
            "C62000000000000000000016",  # Hotd0gShim.m
            "C62000000000000000000017",  # GXHotd0gAccess.m
        ):
            self.assertIn(build_file, sources.group(1))
        # The shared sources are the app's own files, referenced
        # by path — no copies under LilaShiftWidgets/.
        for path in (
            "GestaltX/Facet/App/BadgeIntents.swift",
            "GestaltX/Facet/Core/BadgeStore.swift",
            "GestaltX/Facet/Core/Hotd0g.swift",
            "GestaltX/Facet/Access/Hotd0gShim.m",
            "GestaltX/Splork/GXHotd0gAccess.m",
        ):
            self.assertIn(f"path = {path};", project)
        self.assertFalse((WIDGETS / "BadgeStore.swift").exists())
        self.assertFalse((WIDGETS / "Hotd0g.swift").exists())

    def test_widgets_sources_are_exactly_the_pinned_set(self):
        # No more, no less than the seven pinned sources: a new
        # file swept into the extension (or one dropped) changes
        # what the extension process compiles, and the extension
        # must never grow app-only sources by accident.
        project = self.project
        sources = re.search(
            r"C62000000000000000000022 /\* Sources \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertIsNotNone(sources)
        found = re.findall(r"(C6200000000000000000001[1-9]) /\*", sources.group(1))
        self.assertEqual(
            sorted(found),
            [f"C6200000000000000000001{i}" for i in range(1, 8)])

    def test_widgets_resources_carry_the_generated_catalog(self):
        project = self.project
        resources = re.search(
            r"C62000000000000000000024 /\* Resources \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertIsNotNone(resources)
        self.assertIn("C62000000000000000000018", resources.group(1))


class ExtensionContentTests(unittest.TestCase):
    def test_info_plist_is_a_widgetkit_extension(self):
        info = plistlib.loads((WIDGETS / "Info.plist").read_bytes())
        self.assertEqual(info["NSExtension"]["NSExtensionPointIdentifier"],
                         "com.apple.widgetkit-extension")
        self.assertEqual(info["CFBundlePackageType"], "XPC!")

    def test_entitlements_share_group_and_mach_lookup(self):
        entitlements = plistlib.loads(
            (WIDGETS / "LilaShiftWidgets.entitlements").read_bytes())
        self.assertEqual(
            entitlements["com.apple.security.application-groups"],
            ["group.com.fafa.lilashift.aurora"])
        self.assertEqual(
            entitlements["com.apple.security.exception.mach-lookup.global-name"],
            ["com.apple.siri.VoiceShortcuts.xpc",
             "com.apple.siriactionsd.xpc"])

    def test_three_controls_and_kinds(self):
        widgets = read(WIDGETS / "LilaShiftWidgets.swift")
        for kind in (
            "com.fafa.lilashift.aurora.ClearBadgesAndRespringControl",
            "com.fafa.lilashift.aurora.ClearBadgesControl",
            "com.fafa.lilashift.aurora.RefreshSpringBoardControl",
        ):
            self.assertIn(f'"{kind}"', widgets)
        for symbol in ("ClearBadgesAndRespringControl: ControlWidget",
                       "ClearBadgesControl: ControlWidget",
                       "RefreshSpringBoardControl: ControlWidget",
                       "struct LilaShiftWidgetBundle: WidgetBundle",
                       "WidgetClearBadgesAndRespringIntent(app: targetApp)",
                       "ClearAllBadgesIntent()",
                       "WidgetRefreshSpringBoardIntent()"):
            self.assertIn(symbol, widgets)

    def test_widget_uses_verified_host_container_not_an_arbitrary_suite(self):
        intents = read(ROOT / "GestaltX/Facet/App/BadgeIntents.swift")
        bridge = intents.split("enum RespringBridge {", 1)[1].split("struct BadgeAppEntity:", 1)[0]
        self.assertIn('current.bundleURL.pathExtension == "appex"', bridge)
        self.assertIn('parent.pathExtension == "app"', bridge)
        self.assertIn('let current = "group." + hostIdentifier', bridge)
        self.assertIn('widgetGroupCandidates(hostIdentifier: host?.bundleIdentifier)', bridge)
        self.assertLess(bridge.index('containerURL(forSecurityApplicationGroupIdentifier: group)'),
                        bridge.index("UserDefaults(suiteName: group)"))
        self.assertEqual(bridge.count("UserDefaults(suiteName:"), 1)
        self.assertNotIn("UserDefaults.standard", bridge)
        self.assertNotIn("usableAppGroups", bridge)
        self.assertEqual(bridge.count("sharedDefaults"), 3)

    def test_intents_reuse_badge_store_and_bridge(self):
        intents = read(ROOT / "GestaltX/Facet/App/BadgeIntents.swift")
        self.assertIn("BadgeStore.shared.clearAllBadges", intents)
        self.assertIn("BadgeStore.shared.setBadge", intents)
        self.assertIn("BadgeStore.shared.loadBadges", intents)
        self.assertIn('appGroupIdentifier = "group.com.fafa.lilashift.aurora"',
                      intents)
        self.assertIn("static func consumePending", intents)
        self.assertIn("RespringBridge.request()", intents)
        # Merge (line K + line I2): the app-side single-app badge
        # shortcut is line I2's ClearAppBadgeIntent in
        # Shortcuts/FacetBadgeShortcuts.swift; this file carries
        # the Widget-prefixed control variants instead.
        self.assertIn("struct WidgetClearBadgesAndRespringIntent: AppIntent", intents)
        self.assertIn("struct WidgetRefreshSpringBoardIntent: AppIntent", intents)

    def test_app_consumes_bridge_at_root(self):
        root_view = read(ROOT / "GestaltX/AuroraRootView.swift")
        self.assertIn("RespringBridge.consumePending()", root_view)
        self.assertIn("NeoSpringView()", root_view)
        self.assertIn("bridgeRespringPresented", root_view)

    def test_intents_registered_in_single_provider(self):
        provider = read(ROOT / "GestaltX/NetworkHub/NetworkHubShortcuts.swift")
        for intent in ("ClearBadgesAndRespringIntent()",
                       "ClearAllAppBadgesIntent()",
                       "ClearAppBadgeIntent()",
                       "RefreshSpringBoardIntent()"):
            self.assertIn(intent, provider)
        self.assertLessEqual(provider.count("AppShortcut("), 10)
        # Still exactly one AppShortcutsProvider in the app.
        providers = 0
        for path in (ROOT / "GestaltX").rglob("*.swift"):
            providers += path.read_text(encoding="utf-8").count(
                ": AppShortcutsProvider")
        self.assertEqual(providers, 1)

    def test_tools_page_explains_manual_adding(self):
        tool = read(ROOT / "GestaltX/Facet/App/RespringTool.swift")
        self.assertIn('L("Control Center Controls")', tool)
        self.assertIn("apps cannot add them for you", tool)
        self.assertIn("tap Add a Control, then search for LilaShift", tool)


class SharedSourceGuardTests(unittest.TestCase):
    """The sources shared with the widget extension must keep
    their app-only references behind `#if !WIDGET_EXTENSION` —
    the guard BadgeStore.swift already uses for IconThemeStore /
    BadgeModel. Build #116 failed exactly here: Hotd0g.swift
    called DeviceAccessProvider (defined in the app-only
    GestaltManager.swift) unguarded, and the type is not in the
    extension's scope."""

    @staticmethod
    def _widget_excluded_lines(text):
        """Line numbers compiled OUT of the widget extension:
        lines inside a `#if !WIDGET_EXTENSION` branch (or the
        `#else` branch of `#if WIDGET_EXTENSION`)."""
        excluded = set()
        stack = []  # frames: (kind, in_else); kind in {"notw", "w", "other"}
        for lineno, raw in enumerate(text.splitlines(), 1):
            line = raw.strip()
            if re.match(r"#if\s+!WIDGET_EXTENSION\b", line):
                stack.append(("notw", False))
                continue
            if re.match(r"#if\s+WIDGET_EXTENSION\b", line):
                stack.append(("w", False))
                continue
            if line.startswith("#if"):
                stack.append(("other", False))
                continue
            if line.startswith("#else") or line.startswith("#elseif"):
                if stack:
                    kind, _ = stack[-1]
                    stack[-1] = (kind, True)
                continue
            if line.startswith("#endif"):
                if stack:
                    stack.pop()
                continue
            if any((kind == "notw" and not in_else) or
                   (kind == "w" and in_else)
                   for kind, in_else in stack):
                excluded.add(lineno)
        return excluded

    def test_hotd0g_device_access_provider_is_widget_guarded(self):
        hotd0g = read(ROOT / "GestaltX/Facet/Core/Hotd0g.swift")
        excluded = self._widget_excluded_lines(hotd0g)
        hits = [n for n, line in enumerate(hotd0g.splitlines(), 1)
                if "DeviceAccessProvider" in line
                and not line.strip().startswith("//")]
        self.assertTrue(hits, "expected the token-path invalidation calls")
        for n in hits:
            self.assertIn(
                n, excluded,
                f"Hotd0g.swift:{n} references DeviceAccessProvider "
                "outside a #if !WIDGET_EXTENSION guard")

    def test_device_access_provider_stays_app_only(self):
        manager = read(ROOT / "GestaltX/GestaltManager.swift")
        self.assertIn("enum DeviceAccessProvider", manager)
        # Its home file is not one of the widget sources.
        project = read(PROJECT)
        sources = re.search(
            r"C62000000000000000000022 /\* Sources \*/ = \{(.*?)\n\t\t\};",
            project, re.S)
        self.assertNotIn("GestaltManager", sources.group(1))


class PackagingChainTests(unittest.TestCase):
    def test_unsigned_verifier_knows_widgets_in_both_variants(self):
        verifier = read(ROOT / "scripts/verify-aurora-unsigned.py")
        self.assertIn('WIDGETS = ("LilaShiftWidgets.appex", BUNDLE + ".Widgets",',
                      verifier)
        self.assertIn('"com.apple.widgetkit-extension")', verifier)
        self.assertEqual(verifier.count(
            'BUNDLE + ".Widgets": "LilaShiftWidgets/LilaShiftWidgets.entitlements"'), 2)

    def test_adhoc_chain_signs_and_verifies_widgets(self):
        script = read(ROOT / ".github/scripts/package-adhoc-variant.sh")
        self.assertIn(
            'codesign -f -s - --entitlements '
            'LilaShiftWidgets/LilaShiftWidgets.entitlements "$widgets"', script)
        verifier = read(ROOT / "scripts/verify-adhoc-ipa.py")
        self.assertIn('WIDGETS_ID = BUNDLE + ".Widgets"', verifier)
        self.assertIn("LilaShiftWidgets.appex/Info.plist", verifier)
        self.assertIn("Widgets extension groups are not exactly the Aurora group",
                      verifier)

    def test_build_ipa_signs_and_verifies_widgets(self):
        script = read(ROOT / ".github/scripts/build-ipa.sh")
        self.assertIn("LilaShiftWidgets/LilaShiftWidgets.entitlements", script)
        self.assertIn('"LilaShiftWidgets.appex": ".Widgets"', script)
        self.assertIn('len(info_paths) != 3', script)

    def test_product_target_and_codemagic_pin_widgets(self):
        product = read(ROOT / "scripts/verify-product-target.py")
        self.assertIn('WIDGETS_EMBED = "C62000000000000000000019"', product)
        self.assertIn('"LilaShiftWidgets.appex"', product)
        codemagic = read(ROOT / "codemagic.yaml")
        unsigned = codemagic.split("lilashift-unsigned:", 1)[1]
        self.assertIn('test -d "$app/PlugIns/LilaShiftWidgets.appex"', unsigned)
        self.assertIn("mac_mini_m4", codemagic)

    def test_signing_policy_and_ota_classifier_know_widgets(self):
        policy = read(ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift")
        self.assertIn('widgetsID = aurora + ".Widgets"', policy)
        self.assertIn("[aurora, shareID, widgetsID, tunnelID]", policy)
        self.assertIn("[aurora, shareID, widgetsID]", policy)
        self.assertIn("if id == aurora || id == tunnelID {", policy)
        ota = read(ROOT / "GestaltX/OTA/OTAModels.swift")
        self.assertIn('[aurora, aurora + ".ShareExtension", aurora + ".Widgets"]', ota)
        self.assertIn('aurora + ".Widgets", aurora + ".PacketTunnel"]', ota)


class NoticesTests(unittest.TestCase):
    def test_facet_widgets_registered_in_both_notices(self):
        md = read(ROOT / "THIRD_PARTY_NOTICES.md")
        txt = read(ROOT / "GestaltX/Licenses/ThirdPartyNotices.txt")
        self.assertEqual(md, txt)
        for needle in ("Facet v0.2.6", "BadgeIntents.swift",
                       "LilaShiftWidgets", "ControlWidget"):
            self.assertIn(needle, md)


if __name__ == "__main__":
    unittest.main()
