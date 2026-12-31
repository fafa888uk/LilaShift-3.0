# SPDX-License-Identifier: GPL-3.0-only
"""Cross-target wiring guards. Algorithm cases live in InstalledGroupPlanTests.swift."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


class InstalledGroupWiringTests(unittest.TestCase):
    def test_products_compile_the_same_resolver_and_reader(self):
        pbx = read("GestaltX.xcodeproj/project.pbxproj")
        phases = dict(re.findall(
            r"^\s*([A-F0-9]{24})(?: /\*[^\r\n]*?\*/)? = \{\s*isa = PBXSourcesBuildPhase;[^{}]*?files = \((.*?)\);",
            pbx, re.S | re.M))
        found = {}
        for target in re.findall(r"isa = PBXNativeTarget;(.*?)\n\t\t\};", pbx, re.S):
            kind = re.search(r'productType = "com.apple.product-type.([^"]+)";', target)[1]
            if kind not in ("application", "app-extension"):
                continue
            name = re.search(r"\bproductName = (\w+);", target)[1]
            references = re.findall(r"\b[A-F0-9]{24}\b", re.search(
                r"buildPhases = \((.*?)\);", target, re.S)[1])
            sources = "\n".join(phases.get(ref, "") for ref in references)
            with self.subTest(name=name):
                builds = re.findall(r"([0-9A-F]{24}) /\* InstalledAppGroups.swift in Sources", sources)
                self.assertTrue(builds)
                self.assertEqual(builds, [builds[0]])
                self.assertNotIn(builds[0], found.values())
                found[name] = builds[0]
                if kind == "app-extension":
                    self.assertIn("GXEntitlementsReader.m in Sources", sources)
                else:
                    self.assertIn("fileSystemSynchronizedGroups", target)
        self.assertEqual(set(found), {"GestaltX", "GestaltXShare", "LilaShiftWidgets", "LilaShiftPacketTunnel"})
        tunnel = [block for block in re.findall(r"buildSettings = \{(.*?)\n\s*\};", pbx, re.S)
                  if "CODE_SIGN_ENTITLEMENTS = NetworkHubPacketTunnel/PacketTunnel.entitlements;" in block]
        self.assertTrue(tunnel)
        for block in tunnel:
            self.assertIn("SWIFT_OBJC_BRIDGING_HEADER = GestaltX/GXEntitlementsReader.h;", block)
        self.assertIn("GXEntitlementsReader.h", read("LilaShiftWidgets/LilaShiftWidgets-Bridging-Header.h"))
        self.assertIn("InstalledGroupPlanTests.swift in Sources", pbx)
        self.assertIn("InstalledGroupPlanTests.swift", read("tests/Presentation/stage_portable.py"))

    def test_role_scoped_use_no_fixed_group_or_raw_first_entitlement(self):
        files = {
            "Shared/SharedAppGroups.swift": ["InstalledAppGroups.shareContainers", "defaults(for: .share)"],
            "Shared/SharedNetworkInbox.swift": ["InstalledAppGroups.shareContainers"],
            "Shared/SharedFileRouting.swift": ["InstalledAppGroups.shareContainers"],
            "GestaltX/Facet/App/BadgeIntents.swift": ["defaults(for: .widget)"],
            "GestaltX/NetworkHub/NetworkHubTunnelView.swift": ["InstalledAppGroups.tunnelContainers"],
            "NetworkHubPacketTunnel/PacketTunnelProvider.swift": ["InstalledAppGroups.tunnelContainers"],
        }
        for path, references in files.items():
            with self.subTest(path=path):
                src = read(path)
                for item in references:
                    self.assertIn(item, src)
                for obsolete in ('"group.com.', "usableAppGroups().", "signedAppGroups().first",
                                 "forSecurityApplicationGroupIdentifier:"):
                    self.assertNotIn(obsolete, src)
        for path, names in (
            ("GestaltX/NetworkHub/NetworkHubTunnelView.swift",
             ("intentContainerURLs", "storeDirectory", "candidateContainers")),
            ("NetworkHubPacketTunnel/PacketTunnelProvider.swift", ("storeDirectory", "candidateContainers"))
        ):
            for name in names:
                section = read(path).split("private static var " + name + ":", 1)[1].split("}", 1)[0]
                self.assertIn("InstalledAppGroups.tunnelContainers", section)

    def test_declarations_team_local_permission_and_os_checks(self):
        src = read("Shared/InstalledAppGroups.swift")
        for item in ("host.groups.intersection(other.groups)", "common.formIntersection",
                     "other.team == host.team", "matches.count == 1", "current.process == peer",
                     "GXEntitlementsReader.effectiveAppGroups()", "liveContainerActiveAppGroup()",
                     "FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:",
                     "url.isFileURL", "url.standardizedFileURL", "properties.isSymbolicLink == false",
                     "com.apple.widgetkit-extension", "com.apple.share-services",
                     "com.apple.networkextension.packet-tunnel"):
            self.assertIn(item, src)
        for forbidden in ("group.com.", "UserDefaults.standard", "SigningStorage",
                          "URLSession", "print(", "NSLog("):
            self.assertNotIn(forbidden, src)
        self.assertNotRegex(src, r'"group\.[A-Za-z0-9]')  # no embedded signer/team names
        worker = read("GestaltX/Signing/SigningWorker.swift")
        self.assertIn("InstalledAppGroups.invalidate()", worker)
        self.assertNotIn("forSecurityApplicationGroupIdentifier: SigningPolicy.sharedGroup", worker)
        self.assertIn("!mainGroups.isDisjoint(with: shareGroups)", worker)
        self.assertIn("mainProfile?.team == shareProfile?.team", worker)

    def test_installed_counts_are_per_peer_not_imported_profile_grants(self):
        worker = read("GestaltX/Signing/SigningWorker.swift")
        self.assertIn("for peer in InstalledGroupPlan.Peer.allCases", worker)
        self.assertIn("InstalledAppGroups.measuredContainerCount(for: peer)", worker)
        resolver = read("Shared/InstalledAppGroups.swift")
        self.assertIn("current.plan.peers[peer] != nil else { return nil }", resolver)
        self.assertIn("if let result, result.cacheable { cached = result }", resolver)
        self.assertIn("guard let other = grants(bundle) else {", resolver)
        self.assertIn("cacheable = false", resolver)
        report = read("GestaltX/Signing/SigningView.swift").split("struct SigningCapabilityView: View", 1)[1]
        for role in ("share", "widget", "tunnel"):
            self.assertRegex(report, r"installedGroupRow\(signCopy\(.*\), \." + role + r"\)")
        self.assertIn("!center.overviewStale, let count = overview.installedGroupCounts[peer]", report)
        self.assertIn("Not measured", report)
        self.assertNotIn("appGroupContainerReachable", report)

    def test_share_and_network_storage_read_back_before_reporting_success(self):
        inbox = read("Shared/SharedNetworkInbox.swift")
        self.assertLess(inbox.index("confirmed == recipient"), inbox.index("published = true"))
        self.assertLess(inbox.index("stored == envelope, key == current"), inbox.index("return Entry(id:"))
        routing = read("Shared/SharedFileRouting.swift")
        self.assertLess(routing.index("saved == metadata"), routing.index("moveItem(at: staging"))
        vault = read("GestaltX/NetworkHub/NetworkHubVault.swift").split("private func save(", 1)[1]
        self.assertLess(vault.index("== encrypted"), vault.index("loaded = library"))
        self.assertIn("try self.key(create: false) == key", vault)
