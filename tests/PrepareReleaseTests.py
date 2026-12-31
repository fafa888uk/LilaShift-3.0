#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Tests for scripts/prepare-release.py (release preparation).

Covers version parsing/validation, PR-list parsing, notes
rendering (mirroring the expected output of the Swift
ReleaseNotesTests), project-version reading/bumping, and IPA
SHA-256 recording. Pure logic — no network, no device, no
MobileGestalt cache.

Run: python3 tests/PrepareReleaseTests.py
"""

import hashlib
import importlib.util
import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "prepare-release.py"
CANDIDATE_SCRIPT = ROOT / ".github/scripts/aurora-candidate.py"


def load_prepare_release():
    spec = importlib.util.spec_from_file_location(
        "prepare_release", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


pr = load_prepare_release()


class VersionParsingTests(unittest.TestCase):
    def test_parse_valid_version(self):
        self.assertEqual(
            pr.parse_version("1.0.8", "11130113"), ("1.0.8", 11130113))
        self.assertEqual(
            pr.parse_version("0.0.0", "1"), ("0.0.0", 1))
        # Two-part marketing versions are valid since 6.3
        # (user decision, 2026-12-29).
        self.assertEqual(
            pr.parse_version("6.3", "60000036"), ("6.3", 60000036))

    def test_parse_rejects_malformed_marketing_version(self):
        for bad in ("1", "2026.12.31.1000", "01.0.8", "01.0", "1.0.x", "",
                    "1..8", "1.0.8 ", " 1.0.8", "v1.0.8", "6."):
            with self.subTest(value=bad):
                self.assertIsNone(pr.parse_version(bad, "11130113"))

    def test_parse_rejects_invalid_build(self):
        for bad in ("0", "01", "abc", "", "-1", "99999999999999999999"):
            with self.subTest(value=bad):
                self.assertIsNone(pr.parse_version("1.0.8", bad))

    def test_is_valid_marketing_and_build(self):
        self.assertTrue(pr.is_valid_marketing("1.0.7"))
        self.assertTrue(pr.is_valid_marketing("1.0"))
        self.assertFalse(pr.is_valid_marketing("1"))
        self.assertTrue(pr.is_valid_build("11130112"))
        self.assertFalse(pr.is_valid_build("0"))
        self.assertFalse(pr.is_valid_build("01"))


class NotesRenderingTests(unittest.TestCase):
    def test_render_empty_notes(self):
        self.assertEqual(
            pr.render_notes("1.0.8", 11130113, []),
            "## LilaShift 1.0.8 (Build 11130113)\n")

    def test_render_groups_sections_and_keeps_order(self):
        # Mirrors Swift ReleaseNotesTests.testRenderGroupsSectionsAndKeepsOrder.
        entries = [
            {"number": 9, "title": "Add snapshot tests", "section": "added"},
            {"number": None, "title": "Manual item", "section": "added"},
            {"number": 8, "title": "Fix a bug", "section": "fixed"},
        ]
        self.assertEqual(
            pr.render_notes("1.0.8", 11130113, entries,
                            "Known limitation: none."),
            "## LilaShift 1.0.8 (Build 11130113)\n"
            "\n"
            "### Added\n"
            "\n"
            "- Add snapshot tests (#9)\n"
            "- Manual item\n"
            "\n"
            "### Fixed\n"
            "\n"
            "- Fix a bug (#8)\n"
            "\n"
            "### Notes\n"
            "\n"
            "Known limitation: none.\n")

    def test_render_omits_empty_sections_and_blank_notes(self):
        # Mirrors Swift ReleaseNotesTests.testRenderOmitsEmptySectionsAndBlankNotes.
        entries = [
            {"number": 7, "title": "Change the theme", "section": "changed"},
        ]
        self.assertEqual(
            pr.render_notes("1.0.8", 11130113, entries, "   \n  "),
            "## LilaShift 1.0.8 (Build 11130113)\n"
            "\n"
            "### Changed\n"
            "\n"
            "- Change the theme (#7)\n")

    def test_render_sections_appear_in_added_changed_fixed_order(self):
        # Input order is fixed, changed, added; output must still be
        # Added, Changed, Fixed.
        entries = [
            {"number": 3, "title": "Fix it", "section": "fixed"},
            {"number": 2, "title": "Change it", "section": "changed"},
            {"number": 1, "title": "Add it", "section": "added"},
        ]
        rendered = pr.render_notes("1.0.8", 11130113, entries)
        self.assertLess(rendered.index("### Added"),
                        rendered.index("### Changed"))
        self.assertLess(rendered.index("### Changed"),
                        rendered.index("### Fixed"))
        self.assertTrue(rendered.endswith("\n"))
        self.assertFalse(rendered.endswith("\n\n"))


class PrsParsingTests(unittest.TestCase):
    def _write_prs(self, directory, text):
        path = Path(directory) / "prs.txt"
        path.write_text(text, encoding="utf-8")
        return path

    def test_parse_valid_prs(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_prs(
                tmp,
                "9|added|SwiftUI snapshot tests\n"
                "8|fixed|Diagnostics actor isolation in tests\n")
            entries = pr.parse_prs_file(path)
        self.assertEqual(entries, [
            {"number": 9, "title": "SwiftUI snapshot tests", "section": "added"},
            {"number": 8, "title": "Diagnostics actor isolation in tests",
             "section": "fixed"},
        ])

    def test_parse_skips_comments_and_blank_lines(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_prs(
                tmp,
                "# a comment\n"
                "\n"
                "9|added|SwiftUI snapshot tests\n"
                "   \n")
            entries = pr.parse_prs_file(path)
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0]["number"], 9)

    def test_parse_empty_number_is_a_manual_item(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_prs(tmp, "|added|Manual item\n")
            entries = pr.parse_prs_file(path)
        self.assertEqual(entries, [
            {"number": None, "title": "Manual item", "section": "added"},
        ])

    def test_parse_rejects_malformed_lines(self):
        bad_lines = [
            "9|added",                      # missing title
            "0|added|Zero PR number",
            "-1|added|Negative PR number",
            "abc|added|Non-numeric PR number",
            "9|other|Unknown section",
            "9|added|   ",                  # empty title
        ]
        for bad in bad_lines:
            with tempfile.TemporaryDirectory() as tmp:
                path = self._write_prs(tmp, bad + "\n")
                with self.subTest(line=bad):
                    with self.assertRaises(ValueError):
                        pr.parse_prs_file(path)


class ProjectVersionTests(unittest.TestCase):
    PBXPROJ_SAMPLE = (
        "\t\t\t\tCURRENT_PROJECT_VERSION = 11130112;\n"
        "\t\t\t\tMARKETING_VERSION = 1.0.7;\n"
        "\t\t\t\tCURRENT_PROJECT_VERSION = 11130112;\n"
        "\t\t\t\tMARKETING_VERSION = 1.0.7;\n")

    def _write_pbxproj(self, directory, text):
        path = Path(directory) / "project.pbxproj"
        path.write_text(text, encoding="utf-8")
        return path

    def test_read_project_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_pbxproj(tmp, self.PBXPROJ_SAMPLE)
            self.assertEqual(pr.read_project_version(path), ("1.0.7", 11130112))

    def test_read_rejects_inconsistent_versions(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_pbxproj(
                tmp,
                "\t\t\t\tMARKETING_VERSION = 1.0.7;\n"
                "\t\t\t\tMARKETING_VERSION = 1.0.8;\n"
                "\t\t\t\tCURRENT_PROJECT_VERSION = 11130112;\n")
            self.assertIsNone(pr.read_project_version(path))

    def test_read_rejects_missing_file(self):
        self.assertIsNone(
            pr.read_project_version("/nonexistent/project.pbxproj"))

    def test_read_real_project_version(self):
        # Compare the parsed project, candidate and packaging CLI. A
        # single-target drift still fails, a coordinated bump does not.
        expected = pr.read_project_version()
        self.assertIsNotNone(expected)
        candidate = json.loads((ROOT / "Configuration/AuroraCandidate.json").read_text(encoding="utf-8"))
        self.assertEqual((candidate["version"], candidate["build"], candidate["channel"]),
                         (expected[0], str(expected[1]), "development"))
        outputs = subprocess.check_output([sys.executable, str(CANDIDATE_SCRIPT)], text=True)
        self.assertEqual(outputs.splitlines(), [f"version={expected[0]}", f"build={expected[1]}"])
        magic = (ROOT / "codemagic.yaml").read_text(encoding="utf-8").split("\n  lilashift-unsigned:\n", 1)
        self.assertEqual(len(magic), 2)
        # Codemagic reads version/build from AuroraCandidate.json
        # through the packaging script; it must not carry a
        # hard-coded copy that can drift from the candidate.
        self.assertIn("AuroraCandidate.json", magic[1])
        self.assertIn("package-unsigned-variant.sh", magic[1])
        for key in ("VERSION", "BUILD"):
            marker = f"AURORA_{key}:"
            values = [line.strip() for line in magic[1].splitlines()
                      if line.strip().startswith(marker)]
            self.assertEqual(values, [])

    def test_workflow_uses_only_validated_candidate_outputs(self):
        workflow = (ROOT / ".github/workflows/unsigned-aurora-ipa.yml").read_text(encoding="utf-8")
        request, package = workflow.split("\n  unsigned-ipa:", 1)
        self.assertIn('python3 .github/scripts/aurora-candidate.py >> "$GITHUB_OUTPUT"', request)
        for key in ("version", "build"):
            self.assertIn(key + ": ${{ steps.candidate.outputs." + key + " }}", request)
            marker = f"AURORA_{key.upper()}:"
            values = [line.strip().removeprefix(marker).strip() for line in package.splitlines()
                      if line.strip().startswith(marker)]
            self.assertEqual(values, ["${{ needs.request.outputs." + key + " }}"])

    def test_candidate_rejects_inconsistent_or_invalid_inputs(self):
        read_candidate = runpy.run_path(str(CANDIDATE_SCRIPT))["read_candidate"]
        cfg = {"version": "6.1.0", "build": "60000010", "channel": "development"}
        settings = "MARKETING_VERSION = 6.1.0;\nCURRENT_PROJECT_VERSION = 60000010;\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            config = root / "Configuration/AuroraCandidate.json"
            project = root / "LilaShift.xcodeproj/project.pbxproj"
            config.parent.mkdir()
            project.parent.mkdir()
            config.write_text(json.dumps(cfg), encoding="utf-8")
            project.write_text(settings * 2, encoding="utf-8")
            self.assertEqual(read_candidate(root), (cfg["version"], cfg["build"]))
            for second in ("", settings.replace("60000010", "60000034"),
                           settings.replace("6.1.0", "6.1.1")):
                with self.subTest(second=second), self.assertRaises(ValueError):
                    project.write_text(settings + second, encoding="utf-8")
                    read_candidate(root)
            project.write_text(settings * 2, encoding="utf-8")
            for change in ({"channel": "stable"}, {"build": 60000010}, {"build": "60000000"},
                           {"build": "60000010\nextra=value"}, {"version": "6.1.1"}):
                with self.subTest(change=change), self.assertRaises(ValueError):
                    config.write_text(json.dumps({**cfg, **change}), encoding="utf-8")
                    read_candidate(root)

    def test_quality_branch_is_validation_only(self):
        workflows = ROOT / ".github/workflows"
        branch = "codex/5.7.0-quality-final"
        ci = (workflows / "ios-ci.yml").read_text(encoding="utf-8")
        self.assertIn(branch, ci.split("  pull_request:", 1)[0])
        self.assertIn("python3 .github/scripts/aurora-candidate.py", ci)
        for check in ("aurora-interface-checks.yml", "aurora-signing-checks.yml"):
            self.assertIn("uses: ./.github/workflows/" + check, ci)
            self.assertIn("refs/heads/" + branch, (workflows / check).read_text(encoding="utf-8"))
        self.assertNotIn("unsigned-aurora-ipa.yml", ci)
        unsigned = (workflows / "unsigned-aurora-ipa.yml").read_text(encoding="utf-8")
        self.assertNotIn(branch, unsigned)
        gate = unsigned.split("\n  unsigned-ipa:", 1)[1].split("    needs:", 1)[0]
        self.assertIn("github.ref == 'refs/heads/codex/5.7.0-aurora'", gate)
        self.assertIn("needs.request.outputs.package == 'true'", gate)

    def test_bump_project_version_updates_all_occurrences(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_pbxproj(tmp, self.PBXPROJ_SAMPLE)
            self.assertTrue(
                pr.bump_project_version(path, "1.0.8", 11130113))
            text = path.read_text(encoding="utf-8")
            self.assertEqual(text.count("MARKETING_VERSION = 1.0.8;"), 2)
            self.assertEqual(text.count("CURRENT_PROJECT_VERSION = 11130113;"), 2)
            self.assertEqual(pr.read_project_version(path), ("1.0.8", 11130113))

    def test_bump_rejects_invalid_target(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = self._write_pbxproj(tmp, self.PBXPROJ_SAMPLE)
            with self.assertRaises(ValueError):
                pr.bump_project_version(path, "1", 11130113)
            with self.assertRaises(ValueError):
                pr.bump_project_version(path, "1.0.8", 0)
            # The file is untouched after a failed bump.
            self.assertEqual(pr.read_project_version(path), ("1.0.7", 11130112))


class IpaAndManifestTests(unittest.TestCase):
    def test_sha256_file(self):
        content = b"fake-ipa-bytes"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "LilaShift.ipa"
            path.write_bytes(content)
            digest, size = pr.sha256_file(path)
        self.assertEqual(digest, hashlib.sha256(content).hexdigest())
        self.assertEqual(size, len(content))

    def test_build_manifest(self):
        entries = [
            {"number": 9, "title": "Add snapshot tests", "section": "added"},
        ]
        manifest = pr.build_manifest(
            "1.0.8", 11130113, entries,
            "/tmp/LilaShift.ipa", "deadbeef", 12345)
        self.assertEqual(manifest["marketing_version"], "1.0.8")
        self.assertEqual(manifest["build"], 11130113)
        self.assertEqual(manifest["tag"], "v1.0.8")
        self.assertEqual(manifest["prs"], entries)
        self.assertEqual(manifest["ipa"]["sha256"], "deadbeef")
        self.assertEqual(manifest["ipa"]["size_bytes"], 12345)
        # The manifest must be JSON-serialisable.
        json.dumps(manifest)

    def test_build_manifest_without_ipa(self):
        manifest = pr.build_manifest("1.0.8", 11130113, [], None, None, None)
        self.assertIsNone(manifest["ipa"])


class ReadmeVersionSyncTests(unittest.TestCase):
    """Fixed release-checklist pins for the three READMEs.

    Every version bump must sync, in the same change:
    - the development-source line (line 9) and the version badge of
      README_ZH-CN.md and README_JA.md (they once lagged at 5.7.0
      while README.md moved on — audit C1), and
    - the "latest public release" link on line 9 of all three
      READMEs (they once all pointed at 5.6.0 — audit C2).

    The development version is read from the project itself; the
    formal release below is a deliberate literal: when a new formal
    release ships, update FORMAL_RELEASE and the three links
    together, or this test fails.
    """

    FORMAL_RELEASE = ("6.2.1", "v6.2.1-60000035")
    READMES = ("README.md", "README_ZH-CN.md", "README_JA.md")

    def _line9(self, name):
        lines = (ROOT / name).read_text(encoding="utf-8").splitlines()
        return lines[8]

    def test_localized_readmes_track_development_version(self):
        version, build = pr.read_project_version()
        for name in ("README_ZH-CN.md", "README_JA.md"):
            with self.subTest(readme=name):
                text = (ROOT / name).read_text(encoding="utf-8")
                self.assertIn(version, self._line9(name))
                self.assertIn(str(build), self._line9(name))
                self.assertIn(f"badge/version-{version}-purple", text)

    def test_all_readmes_point_at_the_formal_release(self):
        version, tag = self.FORMAL_RELEASE
        for name in self.READMES:
            with self.subTest(readme=name):
                line9 = self._line9(name)
                self.assertIn(version, line9)
                self.assertIn(f"releases/tag/{tag}", line9)


if __name__ == "__main__":
    unittest.main()
