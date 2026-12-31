"""60000009 container-line wiring checks.

The 60000008 device failure (368 root entries listed, 368
metadata plists unreadable, only LilaShift itself shown) came
from FunContainers using only the hotd0g root grant: a sandbox
extension covers its exact path, and every child directory is
a separate app container. These checks pin the lease-first
architecture that replaced it: LaunchServices inventory for
identity, the GXCustomizationAccess lease for per-container
access, hotd0g as fallback only, and diagnostics that name the
channel that actually failed instead of blaming the token.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


class ContainerLeaseWiringTests(unittest.TestCase):
    def test_scan_enumerates_from_launchservices_inventory(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        body = core.split("static func scan() -> FunContainerScan")[1]
        body = body.split("private static func identify")[0]
        # 60000010 (fix 6): the scan may build the inventory
        # database (discover: true); a read-only pass that comes
        # back empty is named in the problem text instead of
        # collapsing the list.
        self.assertIn("launchApplicationInventory(true)", body)
        self.assertIn("tallyInventory(apps", body)
        tally = core.split("static func tallyInventory")[1]
        tally = tally.split("static func inventoryProblemNote")[0]
        self.assertIn('app["container"] as? String', tally)
        self.assertIn('app["identifier"] as? String', tally)

    def test_residual_identification_is_lease_first(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        body = core.split("private static func identify(")[1]
        body = body.split("private static func metadataProblemText")[0]
        self.assertIn("GXCustomizationAccess.withLease", body)
        self.assertIn("metadataIdentifierDirect", body)
        self.assertIn("metadataIdentifier(of: path)", body)
        # Lease is attempted before the hotd0g fallback read.
        self.assertLess(body.index("withLease"), body.index("metadataIdentifier(of: path)"))

    def test_files_and_toplevel_are_lease_first(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        files = core.split("static func files(in container: FunContainer")[1]
        files = files.split("private static func filesDirect")[0]
        self.assertIn("GXCustomizationAccess.withLease", files)
        self.assertIn("filesViaHotd0g", files)
        top = core.split("static func topLevel(in container: FunContainer)")[1]
        top = top.split("static func")[0]
        self.assertIn("GXCustomizationAccess.withLease", top)
        self.assertIn("Hotd0g.listDirectory", top)

    def test_delete_is_lease_first_with_same_allowlist(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        delete = core.split("static func delete(_ entries: [FunFileEntry]")[1]
        delete = delete.split("private static func isDeletable")[0]
        self.assertIn("GXCustomizationAccess.withLease", delete)
        self.assertIn("deleteDirect", delete)
        self.assertIn("deleteViaHotd0g", delete)

    def test_misleading_token_text_is_gone(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        self.assertNotIn("当前令牌只覆盖了容器根目录", core)
        self.assertNotIn("regenerate the token in the token helper, import it again", core)
        # The corrected text states the token's real scope.
        self.assertIn("令牌只负责列出根目录", core)

    def test_fun_pages_have_no_explanatory_notes(self):
        views = read("LilaShift/FunTools/FunToolsViews.swift")
        self.assertNotIn("note: ft(", views)
        self.assertIn("var note: String? = nil", views)


if __name__ == "__main__":
    unittest.main()
