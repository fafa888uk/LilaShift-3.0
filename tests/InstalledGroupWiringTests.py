# SPDX-License-Identifier: GPL-3.0-only
"""Cross-target wiring guards. Algorithm cases live in InstalledGroupPlanTests.swift."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


class InstalledGroupWiringTests(unittest.TestCase):
    def test_all_four_products_compile_the_same_resolver_and_reader(self):
        pbx = read("LilaShift.xcodeproj/project.pbxproj")
        phases = re.findall(r"isa = PBXSourcesBuildPhase;[^{}]*?files = \((.*?)\);", pbx, re.S)
        products = [phase for phase in phases if "InstalledAppGroups.swift in Sources" in phase]
        self.assertEqual(len(products), 4)
        self.assertEqual(len({re.search(r"([0-9A-F]{24}) /\* InstalledAppGroups.swift", row)[1]
                              for row in products}), 4)
        self.assertEqual(sum("GXEntitlementsReader.m in Sources" in row for row in products), 3)
        self.assertIn("PBXFileSystemSynchronizedRootGroup", pbx)  # app reader via synchronized root
        self.assertEqual(pbx.count("SWIFT_OBJC_BRIDGING_HEADER = LilaShift/GXEntitlementsReader.h;"), 2)
        self.assertIn("GXEntitlementsReader.h", read("LilaShiftWidgets/LilaShiftWidgets-Bridging-Header.h"))
        self.assertIn("InstalledGroupPlanTests.swift in Sources", pbx)
        self.assertIn("InstalledGroupPlanTests.swift", read("tests/Presentation/stage_portable.py"))

    def test_partial_grants_are_retried_and_files_are_verified_before_publication(self):
        routes = read("Shared/InstalledAppGroups.swift")
        self.assertIn("if let result, result.cacheable { cached = result }", routes)
        scanner = routes.split("private static func load()", 1)[1].split("static func routes(", 1)[0]
        self.assertIn("cacheable = false", scanner.split("guard let other = grants(bundle)", 1)[1])
        self.assertIn("cacheable = false", scanner.split("var process: Peer?", 1)[1].split("found[peer", 1)[0])
        for path, markers in (("Shared/SharedNetworkInbox.swift",
                               ["let stored = try SharedPlistInbox.readAttachment(at: temp",
                                "stored == envelope, key == current", "moveItem(at: temp, to: url)"]),
                              ("Shared/SharedFileRouting.swift",
                               ["let saved = try SharedPlistInbox.readAttachment(at: staging",
                                "saved == metadata, facts.fileSize == count", "moveItem(at: staging, to: published)"])):
            source = read(path)
            offsets = [source.index(item) for item in markers]
            self.assertEqual(offsets, sorted(offsets))

    def test_role_scoped_use_no_fixed_group_or_raw_first_entitlement(self):
        files = {
            "Shared/SharedAppGroups.swift": ["InstalledAppGroups.shareContainers", "defaults(for: .share)"],
            "Shared/SharedNetworkInbox.swift": ["InstalledAppGroups.shareContainers"],
            "Shared/SharedFileRouting.swift": ["InstalledAppGroups.shareContainers"],
            "LilaShift/Facet/App/BadgeIntents.swift": ["defaults(for: .widget)"],
            "LilaShift/NetworkHub/NetworkHubTunnelView.swift": ["InstalledAppGroups.tunnelContainers"],
            "NetworkHubPacketTunnel/PacketTunnelProvider.swift": ["InstalledAppGroups.tunnelContainers"],
            "LilaShift/HomeTokenCertStatus.swift": ["ids(for: .share)", "ids(for: .tunnel)", "ids(for: .widget)"]
        }
        for path, references in files.items():
            with self.subTest(path=path):
                src = read(path)
                for item in references:
                    self.assertIn(item, src)
                for obsolete in ('"group.com.', "usableAppGroups().", "signedAppGroups().first",
                                 "forSecurityApplicationGroupIdentifier:"):
                    self.assertNotIn(obsolete, src)
        self.assertEqual(read("LilaShift/NetworkHub/NetworkHubTunnelView.swift").count(
            "InstalledAppGroups.tunnelContainers"), 3)
        self.assertEqual(read("NetworkHubPacketTunnel/PacketTunnelProvider.swift").count(
            "InstalledAppGroups.tunnelContainers"), 2)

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
        self.assertIn("InstalledAppGroups.invalidate()", read("LilaShift/HomeTokenCertStatus.swift"))
        self.assertNotIn("forSecurityApplicationGroupIdentifier: SigningPolicy.sharedGroup",
                         read("LilaShift/Signing/SigningWorker.swift"))

    def test_signing_health_and_home_show_the_same_installed_group_measurements(self):
        home = read("LilaShift/LilaShiftHomeView.swift")
        health = read("LilaShift/SystemTweaksView.swift").split("struct SigningHealthView:", 1)[1]
        health = health.split("struct PairingChannelHealth:", 1)[0]
        self.assertIn("InstalledGroupReadings(grants: grants)", home)
        self.assertIn("InstalledGroupReadings(grants: installedAccess.snapshot.grants)", health)
        self.assertIn("installedAccess.recheckSignature()", health)
        self.assertIn("installedAccess.refreshOnForeground()", health)
        self.assertNotIn("every feature", health)
        self.assertNotIn("InstalledAppGroups.routes", health)
        for role in ("total", "share", "widget", "tunnel"):
            self.assertEqual(home.count(f'accessibilityIdentifier("installed-groups-{role}")'), 1)

    def test_dashboard_displays_counts_not_private_group_identifiers(self):
        home = read("LilaShift/LilaShiftHomeView.swift")
        for role in ("share", "widget", "tunnel"):
            self.assertIn(f"count: grants.{role}ContainerCount", home)
        self.assertNotIn("InstalledAppGroups.routes", home)
