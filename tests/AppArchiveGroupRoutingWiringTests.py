# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the App Group routing of the archive
engine's group-backed roots (6.4.11 hardcoded-group sweep).

Pins:
- `AppArchiveEngine.resolveSource` resolves the `.appGroup` root
  through `InstalledAppGroups` routes (host ∩ peer granted-group
  intersection) and the `.sharedInbox` root through
  `InstalledAppGroups.shareContainers` — the same routing the
  tunnel/share channels already use;
- neither root resolves the source-declared group name
  (`GestaltKeys.group`) directly: neither re-signing line grants
  it, so its container is nil there and the roots silently
  vanished;
- an unresolvable group root stays an explicit nil (the caller
  reports the source as unresolvable), never a faked source;
- repo-wide, no Swift source resolves a container or a defaults
  suite straight from `GestaltKeys.group` anymore;
- `SystemSigningStateSource.appGroupAvailable` in
  `LilaIntelligence.swift` reports availability from ANY usable
  granted group (`!usableAppGroups().isEmpty`), never from a
  membership check against the source-declared group name:
  neither re-signing line grants that name, so the check was
  permanently false and diagnostics showed "Unavailable" while
  granted groups were in fact usable.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class AppArchiveGroupRoutingWiringTests(unittest.TestCase):
    def test_app_group_root_uses_share_route_only(self):
        src = read("GestaltX/AppArchiveEngine.swift")
        self.assertIn("grantedAppGroupContainer()", src)
        # P2-3 unification: `.appGroup` resolves through the SHARE
        # route only — the same container as `.sharedInbox`. The
        # previous Peer-order sweep (share -> widget -> tunnel)
        # could land `.appGroup` archives in a widget/tunnel peer
        # container the share extension never sees, while
        # `.sharedInbox` reported unreachable for the same install.
        helper = src.split("private static func grantedAppGroupContainer()")[1]
        helper = helper.split("\n    }")[0]
        self.assertIn("InstalledAppGroups.shareContainers.first", helper)
        self.assertNotIn("Peer.allCases", helper)
        self.assertNotIn("routes(for: peer)", helper)
        self.assertNotIn("Peer.allCases", src)

    def test_both_group_roots_share_one_container_source(self):
        src = read("GestaltX/AppArchiveEngine.swift")
        # The assertion that pins the two roots to one source:
        # `.sharedInbox` reads shareContainers.first directly and
        # `.appGroup`'s helper returns exactly that same expression.
        self.assertIn("guard let container = InstalledAppGroups.shareContainers.first else { return nil }", src)
        self.assertIn("InstalledAppGroups.shareContainers.first\n    }", src)

    def test_shared_inbox_root_uses_share_containers(self):
        src = read("GestaltX/AppArchiveEngine.swift")
        self.assertIn("InstalledAppGroups.shareContainers.first", src)
        # The inbox keeps its established on-disk layout under the
        # resolved share container.
        self.assertIn('appendingPathComponent("GestaltX/ShareInbox", isDirectory: true)', src)

    def test_no_direct_hardcoded_group_resolution(self):
        src = read("GestaltX/AppArchiveEngine.swift")
        self.assertNotIn("containerURL(forSecurityApplicationGroupIdentifier: GestaltKeys.group)", src)
        self.assertNotIn("forSecurityApplicationGroupIdentifier: GestaltKeys", src)

    def test_unresolvable_root_stays_explicit_nil(self):
        src = read("GestaltX/AppArchiveEngine.swift")
        # Both group-backed roots still guard on the resolved
        # container and return nil when there is none; the view
        # layer turns that nil into a visible error.
        self.assertIn("guard let url = grantedAppGroupContainer() else { return nil }", src)
        self.assertIn("guard let container = InstalledAppGroups.shareContainers.first else { return nil }", src)
        view = read("GestaltX/AppArchiveViews.swift")
        self.assertIn('L("The archive source could not be resolved.")', view)

    def test_lila_intelligence_app_group_availability_uses_any_usable_group(self):
        src = read("GestaltX/LilaIntelligence.swift")
        # Reverse: no membership check of the usable groups against
        # a hardcoded group name — neither the GestaltKeys.group
        # constant nor a group-name string literal.
        self.assertNotIn("usableAppGroups().contains(GestaltKeys.group)", src)
        self.assertNotIn("GestaltKeys.group", src)
        self.assertNotIn('usableAppGroups().contains("group.com.', src)
        self.assertNotIn("usableAppGroups().contains(", src)
        # Positive: availability is pinned to "at least one usable
        # (signed and container-resolvable) group exists".
        self.assertIn("!GXEntitlementsReader.usableAppGroups().isEmpty", src)

    def test_repo_wide_no_direct_group_resolution(self):
        offenders = []
        for base in ("GestaltX", "Shared", "NetworkHubPacketTunnel",
                     "ShareExtension", "LilaShiftWidgets"):
            for path in (ROOT / base).rglob("*.swift"):
                text = path.read_text(encoding="utf-8")
                if ("containerURL(forSecurityApplicationGroupIdentifier: GestaltKeys.group)" in text
                        or "UserDefaults(suiteName: GestaltKeys.group)" in text):
                    offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
