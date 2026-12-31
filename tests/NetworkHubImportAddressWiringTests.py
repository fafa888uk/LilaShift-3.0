# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Network Hub import page address field.

Device report (58000061): with the import type on "HTTPS / sub://"
the page showed only the subscription-name field — no discoverable
place to type the address — and Import then failed with "enter a
valid HTTPS subscription address". Root cause in the old layout:
the address was a bare SecureField whose only label was the
"https://" placeholder and which masked the typed/pasted address
as dots, so the field was effectively invisible; and the only
feedback for an empty address was a dead button or a bottom error.

These checks pin the fixed arrangement: the remote type has its
own labelled address section with a visible (unmasked) text field
and a paste button that goes through the shared accept() path;
tapping Import with an empty address focuses the field and shows
the hint beside it; the other entry points (clipboard section,
files, QR photo/scan) are untouched.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEW = ROOT / "LilaShift" / "NetworkHub" / "NetworkHubImportView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class NetworkHubImportAddressWiringTests(unittest.TestCase):
    def test_remote_type_has_labelled_visible_address_field(self):
        source = read(VIEW)
        # Labelled section for the address.
        self.assertIn('Text(hubText("订阅地址", "Subscription address"))', source)
        # Visible text field bound to the address — NOT a SecureField
        # (which masked the address and hid the field's purpose).
        self.assertIn('TextField(hubText("粘贴订阅地址（https:// 或 sub://）"', source)
        self.assertNotIn('SecureField("https://", text: $address)', source)
        # Still privacy-redacted for screenshots/captures.
        self.assertIn(".privacySensitive()", source)

    def test_address_row_has_paste_button_through_accept(self):
        source = read(VIEW)
        self.assertIn('"doc.on.clipboard"', source)
        # The row's paste button routes through the same accept()
        # classification as every other entry point.
        start = source.index('"doc.on.clipboard"')
        context = source[max(0, start - 900):start]
        self.assertIn("accept(value)", context)

    def test_import_uses_typed_address(self):
        source = read(VIEW)
        # The address field and the submitted value are the same
        # state: input is `remote ? address : text` and Import
        # submits exactly that.
        self.assertIn("private var input: String { remote ? address : text }", source)
        self.assertIn("submitted = model.importText(input, remote: remote, name: name)", source)

    def test_empty_address_focuses_field_with_hint(self):
        source = read(VIEW)
        self.assertIn("@FocusState private var addressFocused: Bool", source)
        self.assertIn(".focused($addressFocused)", source)
        # Submit with an empty remote address: hint + focus, no
        # import attempt, no dead-end.
        self.assertIn("addressHint = true", source)
        self.assertIn("addressFocused = true", source)
        self.assertIn('hubText("先填订阅地址", "Enter the subscription address first.")', source)
        # The Import button must stay tappable in remote mode even
        # with an empty address, or the hint branch is unreachable.
        self.assertIn(".disabled(model.busy || fileInspection != nil || (!remote && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))", source)

    def test_other_entry_points_unchanged(self):
        source = read(VIEW)
        for token in ("从剪贴板粘贴", "从文件导入", "识别相册二维码", "扫描二维码",
                      "HubRuleFilePicker", "HubQRScanner", "inspectFile", "readPhoto"):
            self.assertIn(token, source)


if __name__ == "__main__":
    unittest.main()
