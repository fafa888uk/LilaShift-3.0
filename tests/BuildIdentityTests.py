# SPDX-License-Identifier: GPL-3.0-only
import copy
import hashlib
import json
from pathlib import Path
import runpy
import tempfile
import unittest

POLICY = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/check-aurora-ota-identity.py"))
ORIGINAL = json.loads(POLICY["LEDGER"].read_bytes())


class ProjectIdentityTests(unittest.TestCase):
    def test_current_project_identity_passes(self):
        # The CI "Reject reserved Aurora build numbers" step runs this
        # script with --project; the project's own identity must parse.
        # Two-part versions (e.g. 6.3) are valid, matching the ledger
        # version pattern used in reservation_index.
        candidate = json.loads((Path(__file__).resolve().parents[1] / "Configuration/AuroraCandidate.json").read_bytes())
        self.assertRegex(candidate["version"], r"^[0-9]+(?:\.[0-9]+){1,2}$")
        self.assertRegex(candidate["build"], r"^[1-9][0-9]*$")
        self.assertEqual(POLICY["project_identity"](), (candidate["version"], int(candidate["build"])))


class BuildIdentityTests(unittest.TestCase):
    def test_first_five_records_are_append_only(self):
        rows = ORIGINAL["records"][:5]
        frozen = json.dumps(rows, sort_keys=True, ensure_ascii=False).encode()
        self.assertEqual(hashlib.sha256(frozen).hexdigest(),
                         "9a04c667d7f7367f7c6a712fbf2c35827c87af4ac2576459185aa64273eeedc8")
        self.assertEqual([r["number"] for r in rows], [75, 778, 780, 781, 784])
        self.assertEqual(len({r["sha256"] for r in rows}), 5)
        self.assertEqual([len(r["bundles"]) for r in rows], [3, 2, 2, 2, 2])

    def test_distributed_builds_are_reserved_even_without_an_ota_entry(self):
        for row in ORIGINAL["records"]:
            with self.subTest(run=row["run"]), self.assertRaisesRegex(ValueError, "reserved"):
                POLICY["check"](POLICY["ROOT"], row["version"], row["build"])

    def test_further_collision_missing_history_or_wrong_extension_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            ledger = Path(directory) / "ledger.json"
            for fault in ["collision", "deletion", "extension"]:
                data = copy.deepcopy(ORIGINAL)
                if fault == "collision":
                    new = copy.deepcopy(data["records"][3])
                    new.update(run=1, artifact=2, sha256="a" * 64)
                    data["records"].append(new)
                elif fault == "deletion":
                    del data["records"][1]
                else:
                    data["records"][1]["bundles"][1]["build"] = "1"
                ledger.write_text(json.dumps(data), encoding="utf-8")
                with self.subTest(fault=fault), self.assertRaises(ValueError):
                    POLICY["reservation_index"](ledger)

    def test_renamed_historical_bytes_are_not_a_new_build(self):
        with tempfile.TemporaryDirectory() as directory:
            ledger = Path(directory) / "ledger.json"
            payload = Path(directory) / "renamed.ipa"
            payload.write_bytes(b"identity-only-test-data")
            sample = copy.deepcopy(ORIGINAL)
            sample["records"][1]["sha256"] = hashlib.sha256(payload.read_bytes()).hexdigest()
            ledger.write_text(json.dumps(sample), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "another identity"):
                POLICY["check"](POLICY["ROOT"], "99.0.0", 99999999, payload, ledger)
