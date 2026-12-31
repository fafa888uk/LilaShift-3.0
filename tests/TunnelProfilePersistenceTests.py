# SPDX-License-Identifier: GPL-3.0-only
"""Profile-persistence tests for system-initiated tunnel starts (60000014).

On re-signed installs whose signing carries no usable App Group
container, 60000013 could connect from the app (the configuration
travelled inline in the start options) but the saved VPN profile
held nothing to start from: flipping the switch in system Settings
did nothing (iOS even showed "use the app" on the profile), and
on-demand revive was impossible, so the app carried a permanent
"could not write the shared container" warning (user + customer
reports 2026-12-24, screen recordings). Re-signed installs also
accumulate duplicate profiles, and the app driving the first match
while Settings shows the user-selected one made the two surfaces
disagree about whether the VPN was on.

These tests pin the fix: the configuration (or, for oversized
configurations, its manifest) is persisted in the saved profile's
providerConfiguration; the extension resolves start options first,
then the profile, then the container; auto-reconnect is gated on
any persistence, not only on a container publication; and idle
duplicate profiles are removed on load.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class TunnelProfilePersistenceTests(unittest.TestCase):
    def test_app_persists_inline_configuration_in_profile(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn(
            'proto.providerConfiguration = ["LilaShift.configuration": configuration as NSData]',
            src)

    def test_app_persists_manifest_for_oversized_configuration(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn(
            'proto.providerConfiguration = ["LilaShift.configurationManifest": manifest as NSData]',
            src)

    def test_extension_resolves_profile_before_container(self):
        src = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
        options_at = src.index('options?["LilaShift.configuration"]')
        profile_at = src.index('profile?["LilaShift.configuration"]')
        container_at = src.index("for containerURL in candidateContainers", profile_at)
        self.assertLess(options_at, profile_at,
                        "start options must win over the persisted profile")
        self.assertLess(profile_at, container_at,
                        "the profile must be consulted before the container scan")

    def test_extension_start_reads_saved_profile(self):
        src = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
        self.assertIn(
            "(protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration",
            src)
        self.assertIn("resolve(options: options, profile: profile)", src)

    def test_auto_reconnect_gated_on_any_persistence(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        gate = src.index("private func enableAutoReconnectIfNeeded()")
        region = src[gate:gate + 1200]
        self.assertIn("persistenceGeneration", region)
        self.assertNotIn("let publication", region,
                         "the gate must not require a container publication")

    def test_inline_publish_failure_no_longer_warns(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertNotIn("配置未能写入共享容器：本次可连接", src,
                         "the permanent container warning must be gone: "
                         "profile persistence covers revival for inline configs")

    def test_duplicate_profiles_removed_on_load(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        region_at = src.index("private func reloadManager()")
        region = src[region_at:region_at + 2600]
        self.assertIn("matches.dropFirst()", region)
        self.assertIn("removeFromPreferences()", region)
        self.assertIn("[NEVPNStatus.disconnected, .invalid].contains(duplicate.connection.status)",
                      region,
                      "only idle duplicates may be removed")


if __name__ == "__main__":
    unittest.main()
