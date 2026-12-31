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
shape: publish tries every candidate with protected atomic write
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

    def test_app_write_fallback_is_still_atomic_and_protected(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        helper = src.split("private static func write(_ data: Data, to url: URL)", 1)[1].split(
            "private static func pointer", 1)[0]
        strict = helper.index("options: [.atomic, .completeFileProtection]")
        fallback = helper.index("options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]")
        self.assertLess(strict, fallback)
        self.assertNotIn("try data.write(to: url)", helper)
        self.assertNotIn("options: [.atomic])", helper)

    def test_pointer_and_preferences_are_verified_before_use(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        publish = src.split("in candidates: [URL]) throws -> Publication", 1)[1].split(
            "private static func removeFile", 1)[0]
        self.assertLess(publish.index("for containerURL in candidates"), publish.index("UUID().uuidString"))
        self.assertLess(publish.index("written == data"), publish.index("try write(manifestData"))
        self.assertLess(publish.index("try write(manifestData"), publish.index("== manifestData else"))
        self.assertLess(publish.index("== manifestData else"), publish.index("return pending"))
        self.assertIn("guard try pointer(at: url) == publication.previousPointer", src)
        self.assertIn("guard latestGeneration == publication.manifest.generation", src)
        self.assertIn("saved.providerBundleIdentifier == identifier", src)
        self.assertIn('restored["LilaShift.configuration"] as? Data == configuration', src)
        self.assertIn('from: restored["LilaShift.configurationManifest"] as? Data', src)
        self.assertIn("self.persistenceGeneration == generation", src)
        for path in ("NetworkHubCore/Sources/NetworkHubCore/TunnelTransport.swift",
                     "NetworkHubPacketTunnel/PacketTunnelProvider.swift"):
            self.assertIn('generation.lowercased() != "manifest"', read(path))

    def test_commit_is_scoped_to_verified_predecessor(self):
        src = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        cleanup = src.split("static func commit(_ publication:", 1)[1].split("static func clear()", 1)[0]
        self.assertIn("latestGeneration == publication.manifest.generation", cleanup)
        self.assertIn("pointer(at: url)) == publication.pointer", cleanup)
        self.assertIn("decoded(from: publication.previousPointer)", cleanup)
        self.assertNotIn("contentsOfDirectory", cleanup)
        self.assertNotIn("candidateContainers", cleanup)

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
