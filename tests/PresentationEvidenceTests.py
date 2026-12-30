# SPDX-License-Identifier: GPL-3.0-only
from pathlib import Path
import importlib.util
import json
import os
import tempfile
import unittest
from unittest.mock import patch


def load(module):
    spec = importlib.util.spec_from_file_location(module, Path(__file__).parent / "Presentation" / (module + ".py"))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


screens, xctest = load("verify_screens"), load("verify_xctest")


class EvidenceTests(unittest.TestCase):
    def test_default_and_explicit_selection(self):
        # Isolate the module, not the whole process. Clearing the Windows
        # environment drops process state needed by subsequent git tests.
        with patch.object(screens.os, "environ", {}):
            self.assertEqual(screens.selection(), "all")
            os.environ["AURORA_SUITE"] = "ipad"
            self.assertEqual(screens.selection(), "ipad")
            self.assertEqual(screens.selection("focus"), "focus")
            os.environ["AURORA_SUITE"] = "typo"
            with self.assertRaises(ValueError):
                screens.selection()
        self.assertEqual(len(screens.PHONE), 32)
        self.assertEqual(len(screens.TABLET), 8)

    def test_required_phase_order_and_reuse_rejection(self):
        with patch.object(screens, "check", side_effect=["a", "b", "c", "d", "e"]) as check:
            screens.verify(Path("results"), "all", "a" * 40)
            self.assertEqual([call.args[1] for call in check.call_args_list],
                             ["focus", "focus", "focus", "phone", "ipad"])
        with patch.object(screens, "check", return_value="reused"), self.assertRaises(ValueError):
            screens.verify(Path("results"), "all", "a" * 40)

    def test_missing_capture_skips_source_mismatch_and_small_selection_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "source.txt").write_text("a" * 40)
            (folder / "simulator.txt").write_text("0" * 36)
            summary = dict(result="Passed", failedTests=0, skippedTests=0, passedTests=254,
                           totalTestCount=254, devicesAndConfigurations=[dict(device={
                               "platform": "iOS Simulator", "osVersion": "26.5", "modelName": "iPhone 17"
                           })])
            (folder / "tests.json").write_text(json.dumps([*screens.JOURNEYS,
                "testNetworkRetainsItsPageAfterTabSwitchAndBackground"]))
            attachments = folder / "attachments"
            attachments.mkdir()
            (attachments / "manifest.json").write_text('[{"attachments": []}]')
            for updates, source, message in [
                ({}, "b", "Different source"),
                ({"skippedTests": 1}, "a", "did not pass"),
                ({"passedTests": 253, "totalTestCount": 253}, "a", "fewer"),
                ({}, "a", "missing captures"),
            ]:
                (folder / "summary.json").write_text(json.dumps({**summary, **updates}))
                with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                    screens.check(folder, "phone", source * 40)

    def test_empty_skipped_or_partial_xctest_results_never_pass(self):
        ok = "Test Suite 'All tests' passed\nExecuted 16 tests, with 0 failures"
        xctest.check(ok, 16)
        for invalid in ["", ok.replace("16", "15"), ok.replace("passed", "failed"),
                        ok.replace("with 0", "with 1 test skipped and 0")]:
            with self.assertRaises(ValueError):
                xctest.check(invalid, 16)
