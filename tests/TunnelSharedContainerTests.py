# SPDX-License-Identifier: GPL-3.0-only
"""Shared-container publish resilience tests (60000013).

On re-signed installs the first App Group whose container URL
resolves can refuse writes (the container belongs to a different
app identity), and the complete-file-protection write option is
refused by some group containers. The old publish stopped at the
first resolved container with the strictest write options, threw,
and the UI reported a generic "could not write" warning with the
error discarded — on device this disabled auto-reconnect and
on-demand revive while the connection itself worked (user +
customer reports 2026-12-24). These tests pin the resilient
shape: publish tries every candidate, never silently downgrades file
protection, records where it landed and surfaces the system error.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class TunnelSharedContainerTests(unittest.TestCase):
    def test_app_publish_tries_every_candidate(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("private static var candidateContainers: [URL]", src)
        self.assertIn("for containerURL in candidates", src)
        self.assertIn("let container: URL", src,
                      "the publication must record which container it landed in")

    def test_protected_publication_with_explicit_locked_restart_only(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        body = src.split("private static func write(_ data: Data, to url: URL", 1)[1].split("static func publish", 1)[0]
        self.assertIn("options: [.atomic, .completeFileProtection]", body)
        self.assertIn("allowLockedRestart: Bool = false", body)
        self.assertIn("if allowLockedRestart {", body)
        self.assertIn("options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]", body)
        self.assertNotIn("try data.write(to: url)", body)
        self.assertNotIn("options: [.atomic]", body)
        self.assertIn("allowLockedRestart && origin == .networkHub && delivery == .sharedFile", src)
        self.assertIn("manifest.accepts(written), written == data", src)

    def test_extension_scans_every_candidate(self):
        src = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
        self.assertIn("private static var candidateContainers: [URL]", src)
        self.assertIn("for containerURL in candidateContainers", src)

    def test_caller_surfaces_the_system_reason(self):
        src = read("LilaShift/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("catch let publishError", src)
        self.assertIn("publishError.localizedDescription", src)


if __name__ == "__main__":
    unittest.main()
