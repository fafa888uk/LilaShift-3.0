# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the built-in free subscription preset.

The Swift behaviour tests live in NetworkHubCore/Tests and need
Xcode; these checks run anywhere and pin the facts a merge could
silently drop: the preset exists with its uniform naming scheme,
its address is written in exactly one place in the whole tree, the
library seeds it on open without touching user data, refreshes route
through the renaming apply hook, and the app refuses to delete it.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"
PRESET = CORE / "HubPresetSubscription.swift"
# The provider host of the built-in subscription. The full address
# (which carries an access token in its path) is deliberately not
# reproduced here; these checks pin its uniqueness by host and path
# prefix only.
PRESET_HOST = "isdbh.xueshanlink.com"
PRESET_PATH = "/api/xueshanlink/"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def tree_files():
    for path in ROOT.rglob("*"):
        if ".git" in path.parts or not path.is_file():
            continue
        if path.suffix in {".swift", ".py", ".md", ".json", ".xcstrings",
                           ".yaml", ".yml", ".txt", ".go", ".m", ".h"}:
            yield path


class FreeSubscriptionPresetTests(unittest.TestCase):
    def test_preset_definition_and_naming_scheme(self):
        source = PRESET.read_text(encoding="utf-8")
        self.assertIn("HubPresetSubscription", source)
        self.assertIn('"紫序免费订阅"', source)
        self.assertIn('"紫序免费 · "', source)
        self.assertIn("ensurePresetFreeSubscription", source)
        self.assertIn("applyPresetDisplayNames", source)
        self.assertIn("displayNames(forRawNames:", source)
        # The naming rules the user asked for are all in the cleaner:
        # info lines collapse, multipliers and marketing tokens drop.
        for marker in ("信息提示", "剩余流量", "套餐到期", "专线", "倍率"):
            self.assertIn(marker, source)

    def test_address_written_in_exactly_one_place(self):
        # This test file itself names the host as its search anchor;
        # it is the one legitimate exception besides the preset.
        this_file = Path(__file__).resolve()
        offenders = []
        for path in tree_files():
            if path.resolve() == this_file:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            if PRESET_HOST in text or PRESET_PATH in text:
                offenders.append((path.relative_to(ROOT).as_posix(),
                                  text.count(PRESET_HOST), text.count(PRESET_PATH)))
        self.assertEqual(offenders, [("NetworkHubCore/Sources/NetworkHubCore/"
                                      "HubPresetSubscription.swift", 1, 1)])

    def test_apply_hook_renames_only_the_preset(self):
        data = read("NetworkHubCore/Sources/NetworkHubCore/HubData.swift")
        start = data.index("public mutating func apply(")
        body = data[start:data.index("public func isDue", start)]
        self.assertIn("if isPresetFreeSubscription { applyPresetDisplayNames() }", body)

    def test_model_seeds_on_open_before_due_refresh(self):
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        start = model.index("func open()")
        body = model[start:model.index("func findSharedConfiguration", start)]
        load = body.index("loadLocalLibrary()")
        seed = body.index("ensurePresetFreeSubscription()")
        refresh = body.index("refreshSubscriptions(dueOnly: true)")
        self.assertLess(load, seed)
        self.assertLess(seed, refresh)
        # Seeding goes through the vault transaction, not a bare assignment.
        self.assertIn("vault.update", model[model.index("private func ensurePresetFreeSubscription"):])

    def test_model_refuses_to_delete_preset(self):
        model = read("LilaShift/NetworkHub/NetworkHubModel.swift")
        start = model.index("func removeSubscription(_ id: UUID)")
        body = model[start:model.index("func removeNodes", start)]
        self.assertIn("isPresetFreeSubscription", body)
        self.assertLess(body.index("isPresetFreeSubscription"),
                        body.index("vault.update"))

    def test_view_hides_delete_and_link_copy_for_preset(self):
        view = read("LilaShift/NetworkHub/NetworkHubSubscriptionsView.swift")
        self.assertIn("if !subscription.isPresetFreeSubscription", view)
        delete_guard = view.index("if !subscription.isPresetFreeSubscription")
        delete_button = view.index('hubText("删除", "Delete")', delete_guard)
        self.assertLess(delete_guard, delete_button)
        self.assertIn('hubText("内置", "Built-in")', view)

    def test_localization_keys_exist(self):
        catalog = read("LilaShift/NetworkHub.xcstrings")
        self.assertIn('"Built-in"', catalog)
        self.assertIn('"The built-in LilaShift free subscription cannot be deleted."', catalog)

    def test_swift_behaviour_tests_are_filed(self):
        tests = read("NetworkHubCore/Tests/NetworkHubCoreTests/PresetSubscriptionTests.swift")
        for marker in ("testEnsureSeedsPresetExactlyOnce",
                       "testEnsureLeavesExistingSubscriptionsUntouched",
                       "testDisplayNamesCleanProviderNames",
                       "testRefreshKeepsUserCustomName",
                       "testApplyRenamesPresetNodesOnly"):
            self.assertIn(marker, tests)
        # Fixtures only: the behaviour tests must not carry the real
        # address or real provider hostnames.
        self.assertNotIn(PRESET_HOST, tests)
        self.assertNotIn("xueshanlink", tests)
        self.assertIn("example.test", tests)


if __name__ == "__main__":
    unittest.main()
