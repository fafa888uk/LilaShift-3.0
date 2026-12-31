# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the full-folder Wi-Fi share
(W-19 / 2-35): Basic-Auth PIN gate (random per start or fixed
in the Keychain), 64 KB streaming, folder ZIP under a 2 GiB
budget, sequenced non-overwriting uploads, the unencrypted
warning, and the legacy WiFiShare folder mode kept intact.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "LilaShift" / "FunTools" / "FunWiFiServer.swift"
VIEWS = ROOT / "LilaShift" / "FunTools" / "FunToolsViews.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


class WiFiShareFullWiringTests(unittest.TestCase):
    def test_basic_auth_pin_gate(self):
        server = read(SERVER)
        self.assertIn("enum FunWiFiSharePolicy", server)
        self.assertIn("static func basicAuthPIN(header:", server)
        self.assertIn("static func isAuthorized(pin:", server)
        self.assertIn("WWW-Authenticate: Basic", server)
        self.assertIn('"401 Unauthorized"', server)

    def test_pin_modes_random_and_fixed_keychain(self):
        server = read(SERVER)
        self.assertIn("enum FunWiFiPINMode", server)
        self.assertIn("case randomPerStart", server)
        self.assertIn("case fixed", server)
        self.assertIn("enum FunWiFiFixedPINStore", server)
        self.assertIn("kSecClassGenericPassword", server)
        self.assertIn("FunWiFiFixedPINStore.loadOrCreate()", server)

    def test_streaming_and_zip_budget(self):
        server = read(SERVER)
        self.assertIn("static let chunkSize = 64 * 1024", server)
        self.assertIn("readData(ofLength: FunWiFiSharePolicy.chunkSize)", server)
        self.assertIn("static let zipBudgetBytes: Int64 = 2 * 1_024 * 1_024 * 1_024",
                      server)
        self.assertIn("413 Payload Too Large", server)

    def test_uploads_sequence_never_overwrite(self):
        server = read(SERVER)
        self.assertIn("static func uniqueName(for name:", server)
        self.assertIn('"\\(base) (\\(index))"', server)
        self.assertIn("static func sanitizedUploadName", server)
        self.assertIn("guard allowUpload else", server)

    def test_containment_and_legacy_mode(self):
        server = read(SERVER)
        self.assertIn("static func isContained(path:", server)
        self.assertIn("static func resolve(root:", server)
        # Legacy start() still serves the WiFiShare folder with
        # a random PIN and uploads on.
        self.assertIn("start(root: folder, pinMode: .randomPerStart, allowUpload: true)",
                      server)
        self.assertIn("FunToolsPaths.shareFolder", server)
        # Legacy PIN-in-path URLs still authorize.
        self.assertIn("static func routePath(pin:", server)

    def test_page_wiring_and_risk_warning(self):
        views = read(VIEWS)
        self.assertIn("server.start(root: selectedRoot, pinMode: pinMode", views)
        self.assertIn(".onDisappear { server.stop() }", views)
        self.assertIn("This connection is not encrypted", views)
        self.assertIn("FunWiFiPINMode.randomPerStart", views)
        self.assertIn("FunWiFiPINMode.fixed", views)
        server = read(SERVER)
        self.assertIn("This connection is not encrypted. Anyone on the same Wi-Fi",
                      server)

    def test_notices_registered(self):
        notices = read(NOTICES)
        self.assertIn("Wi-Fi full-folder sharing (design reference, GPL-3.0)",
                      notices)
        self.assertIn("FunWiFiServer.swift", notices)


if __name__ == "__main__":
    unittest.main()
