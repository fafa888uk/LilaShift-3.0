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
SERVER = ROOT / "GestaltX" / "FunTools" / "FunWiFiServer.swift"
VIEWS = ROOT / "GestaltX" / "FunTools" / "FunToolsViews.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


def brace_depth_at_line_starts(text):
    """Maps each line number to the brace depth at its first
    code token, skipping comments and string contents (string
    interpolation re-enters code mode). Returns (depths,
    final_depth, went_negative)."""
    import re as _re

    lines = text.split("\n")
    depths = {}
    depth = 0
    negative = False
    stack = []  # ('line',) ('block', n) ('str', multiline, hashes) ('interp', paren)
    i, line, n = 0, 1, len(text)
    pending = True
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            pending = True
            i += 1
            if stack and stack[-1][0] == "line":
                stack.pop()
            continue
        if stack and stack[-1][0] == "line":
            i += 1
            continue
        if stack and stack[-1][0] == "block":
            if text.startswith("/*", i):
                stack[-1] = ("block", stack[-1][1] + 1)
                i += 2
            elif text.startswith("*/", i):
                d = stack[-1][1] - 1
                if d == 0:
                    stack.pop()
                else:
                    stack[-1] = ("block", d)
                i += 2
            else:
                i += 1
            continue
        if stack and stack[-1][0] == "str":
            _, multiline, hashes = stack[-1]
            if multiline and text.startswith('"""' + "#" * hashes, i):
                stack.pop()
                i += 3 + hashes
                continue
            if not multiline:
                if c == "\n":
                    stack.pop()
                    continue
                if text.startswith('"' + "#" * hashes, i):
                    stack.pop()
                    i += 1 + hashes
                    continue
            if hashes == 0 and c == "\\" and i + 1 < n and text[i + 1] == "(":
                stack.append(("interp", 1))
                i += 2
                continue
            if hashes > 0 and text.startswith("\\" + "#" * hashes + "(", i):
                stack.append(("interp", 1))
                i += 2 + hashes
                continue
            i += 1 if hashes else 2 if c == "\\" else 1
            continue
        if text.startswith("//", i):
            stack.append(("line",))
            i += 2
            continue
        if text.startswith("/*", i):
            stack.append(("block", 1))
            i += 2
            continue
        m = _re.match(r'(#*)"""', text[i:i + 8])
        if m:
            stack.append(("str", True, len(m.group(1))))
            i += len(m.group(0))
            continue
        m = _re.match(r'(#*)"', text[i:i + 8])
        if m:
            stack.append(("str", False, len(m.group(1))))
            i += len(m.group(0))
            continue
        if c == "(" and stack and stack[-1][0] == "interp":
            stack[-1] = ("interp", stack[-1][1] + 1)
            i += 1
            continue
        if c == ")" and stack and stack[-1][0] == "interp":
            p = stack[-1][1] - 1
            if p == 0:
                stack.pop()
            else:
                stack[-1] = ("interp", p)
            i += 1
            continue
        if pending and not c.isspace():
            depths.setdefault(line, depth)
            pending = False
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth < 0:
                negative = True
                depth = 0
        i += 1
    return depths, depth, negative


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

    def test_policy_members_stay_inside_the_enum(self):
        # Structural pin: an extra closing brace after
        # isAuthorized once closed FunWiFiSharePolicy early and
        # pushed five static members to the top level, which
        # broke the test target's build ("Static methods may
        # only be declared on a type"). Braces must balance and
        # every policy member must sit inside the enum.
        server = read(SERVER)
        depths, final_depth, negative = brace_depth_at_line_starts(server)
        self.assertFalse(negative, "brace depth went negative")
        self.assertEqual(final_depth, 0, "braces do not balance")
        lines = server.split("\n")
        for name in ("basicAuthPIN", "constantTimeEqual", "isAuthorized",
                     "routePath", "isContained", "resolve", "uniqueName",
                     "sanitizedUploadName"):
            for lineno, text_line in enumerate(lines, 1):
                if f"static func {name}" in text_line:
                    self.assertEqual(
                        depths.get(lineno), 1,
                        f"{name} must be a direct member of the enum "
                        f"(line starts at depth {depths.get(lineno)})")
                    break
            else:
                self.fail(f"static func {name} not found")


if __name__ == "__main__":
    unittest.main()
