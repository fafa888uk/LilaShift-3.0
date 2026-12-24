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
shape: publish tries every candidate with degrading write
options, the publication records where it landed, the extension
scans every candidate when reviving, and the caller surfaces the
system's own error text.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class TunnelSharedContainerTests(unittest.TestCase):
    def test_app_publish_tries_every_candidate(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("private static var candidateContainers: [URL]", src)
        self.assertIn("for containerURL in candidates", src)
        self.assertIn("let container: URL", src,
                      "the publication must record which container it landed in")

    def test_app_write_options_degrade(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        strict = src.index("options: [.atomic, .completeFileProtection]")
        plain = src.index("try data.write(to: url)", strict)
        self.assertLess(strict, plain,
                        "a plain fallback write must follow the protected attempt")

    def test_extension_scans_every_candidate(self):
        src = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
        self.assertIn("private static var candidateContainers: [URL]", src)
        self.assertIn("for containerURL in candidateContainers", src)

    def test_caller_surfaces_the_system_reason(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("catch let publishError", src)
        self.assertIn("publishError.localizedDescription", src)


if __name__ == "__main__":
    unittest.main()
