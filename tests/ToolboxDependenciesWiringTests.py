# SPDX-License-Identifier: GPL-3.0-only
"""Pin the build surface behind the Codemagic #120 failure report.

The #120 report claimed the XCTest step failed compiling
`ios/Aurora/AuroraApp.swift` with `cannot find type
'ToolboxDependencies' in scope` while "Building project Aurora with
scheme Aurora". That failure cannot be produced by this repository:

- no commit in the repo's history ever touched an `ios/` path
  (`git log --all -- ios/` is empty) and no tracked file sits under
  `ios/`;
- the string `ToolboxDependencies` appears in no tracked source and
  in no commit diff (pickaxe over all refs is empty);
- the only Xcode project outside `tests/` is LilaShift.xcodeproj, its
  only shared scheme is GestaltX, and the `lilashift-ios` workflow in
  codemagic.yaml only ever invokes xcodebuild against that project
  and scheme.

These tests pin those facts plus the general invariant the report
gestured at: if a future change ever imports a caller that references
`ToolboxDependencies`, the definition must land in the same target's
effective source set (and provide `.live` when the caller uses it),
so the mistake is caught locally instead of on CI.
"""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PBXPROJ = ROOT / "LilaShift.xcodeproj" / "project.pbxproj"


def tracked_files():
    out = subprocess.run(["git", "ls-files"], cwd=ROOT, check=True,
                         capture_output=True, text=True).stdout
    return out.splitlines()


def parse_objects(text):
    """Brace-balancing pbxproj object parse (first occurrence wins:
    PBXProject TargetAttributes re-uses target ids as nested keys)."""
    objects = {}
    for m in re.finditer(r"(\w+)(?:\s*/\*([^*]*)\*/)?\s*= \{", text):
        depth, i = 1, m.end()
        while i < len(text) and depth:
            if text[i] == "{":
                depth += 1
            elif text[i] == "}":
                depth -= 1
            i += 1
        if m.group(1) not in objects:
            objects[m.group(1)] = ((m.group(2) or "").strip(),
                                   text[m.end():i - 1])
    return objects


def field(body, name):
    m = re.search(rf"\b{name} = \"?([^\";]+?)\"?;", body)
    return m.group(1).strip() if m else None


def id_list(body, name):
    m = re.search(rf"\b{name} = \((.*?)\);", body, re.S)
    if not m:
        return []
    return re.findall(r"(\w+)(?:\s*/\*[^*]*\*/)?\s*,", m.group(1))


def target_source_sets(tracked):
    """Native target name -> set of repo-relative source paths,
    expanding synchronized root groups and explicit Sources phases."""
    text = PBXPROJ.read_text(encoding="utf-8")
    objects = parse_objects(text)
    tracked_set = set(tracked)
    by_name = {}
    for rel in tracked:
        by_name.setdefault(Path(rel).name, []).append(rel)

    sync_paths, build_files, file_refs = {}, {}, {}
    for oid, (comment, body) in objects.items():
        isa = field(body, "isa")
        if isa == "PBXFileSystemSynchronizedRootGroup":
            sync_paths[oid] = field(body, "path")
        elif isa == "PBXBuildFile":
            ref = re.search(r"fileRef = (\w+)", body)
            if ref:
                build_files[oid] = ref.group(1)
        elif isa == "PBXFileReference":
            path = field(body, "path")
            if path:
                file_refs[oid] = path

    def resolve(ref_id):
        raw = file_refs.get(ref_id)
        if raw is None:
            return None
        cand = raw
        while cand.startswith("../"):
            cand = cand[3:]
        if cand in tracked_set:
            return cand
        suffix = [t for t in tracked if t.endswith("/" + cand)]
        if len(suffix) == 1:
            return suffix[0]
        names = by_name.get(Path(raw).name, [])
        return names[0] if len(names) == 1 else None

    targets = {}
    for oid, (comment, body) in objects.items():
        if field(body, "isa") != "PBXNativeTarget":
            continue
        name = field(body, "name") or comment
        sources = set()
        for gid in id_list(body, "fileSystemSynchronizedGroups"):
            base = (ROOT / sync_paths[gid]).resolve()
            if base.is_dir():
                for path in base.rglob("*"):
                    if path.is_file():
                        sources.add(
                            path.relative_to(ROOT.resolve()).as_posix())
        for phase_id in id_list(body, "buildPhases"):
            phase = objects.get(phase_id, ("", ""))[1]
            if field(phase, "isa") != "PBXSourcesBuildPhase":
                continue
            for entry in id_list(phase, "files"):
                resolved = resolve(build_files.get(entry, ""))
                if resolved:
                    sources.add(resolved)
        targets[name] = sources
    return targets


class WorkflowBuildSurfaceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tracked = tracked_files()
        yaml = (ROOT / "codemagic.yaml").read_text(encoding="utf-8")
        start = yaml.index("  lilashift-ios:\n")
        nxt = re.search(r"^  [a-z][a-z0-9-]*:\s*$", yaml[start + 1:],
                        re.M)
        cls.workflow = yaml[start:start + 1 + nxt.start()]

    def test_workflow_uses_lilashift_project_and_existing_scheme(self):
        projects = re.findall(r"(?<!-)-project\s+(\S+)", self.workflow)
        schemes = re.findall(r"(?<!-)-scheme\s+(\S+)", self.workflow)
        self.assertTrue(projects, "workflow must invoke xcodebuild")
        self.assertEqual(set(projects), {"LilaShift.xcodeproj"})
        self.assertEqual(set(schemes), {"GestaltX"})

    def test_only_one_xcodeproj_and_scheme_outside_tests(self):
        projects = [t for t in self.tracked
                    if t.endswith(".xcodeproj/project.pbxproj")
                    and not t.startswith("tests/")]
        self.assertEqual(projects,
                         ["LilaShift.xcodeproj/project.pbxproj"])
        schemes = [t for t in self.tracked
                   if t.startswith("LilaShift.xcodeproj/")
                   and t.endswith(".xcscheme")]
        self.assertEqual(
            schemes,
            ["LilaShift.xcodeproj/xcshareddata/xcschemes/"
             "GestaltX.xcscheme"])

    def test_no_ios_tree_is_tracked(self):
        self.assertEqual([t for t in self.tracked
                          if t.startswith("ios/")], [])


class ToolboxDependenciesInvariantTests(unittest.TestCase):
    """Caller-without-definition must be impossible to land quietly:
    any tracked Swift file referencing ToolboxDependencies forces a
    definition inside the same target's effective source set."""

    REFERENCE = re.compile(r"\bToolboxDependencies\b")
    DEFINITION = re.compile(
        r"\b(?:struct|class|enum|protocol|actor)\s+ToolboxDependencies\b")

    @classmethod
    def setUpClass(cls):
        cls.tracked = tracked_files()
        cls.targets = target_source_sets(cls.tracked)
        cls.swift = {}
        for rel in cls.tracked:
            if rel.endswith(".swift"):
                cls.swift[rel] = (ROOT / rel).read_text(
                    encoding="utf-8", errors="replace")
        cls.referencing = [rel for rel, text in cls.swift.items()
                           if cls.REFERENCE.search(text)]
        cls.definitions = [rel for rel, text in cls.swift.items()
                           if cls.DEFINITION.search(text)]

    def test_scan_actually_ran(self):
        self.assertGreater(len(self.swift), 500)
        self.assertGreaterEqual(len(self.targets), 6)

    def test_every_reference_has_a_definition_in_the_same_target(self):
        for rel in self.referencing:
            with self.subTest(file=rel):
                owners = [name for name, srcs in self.targets.items()
                          if rel in srcs]
                self.assertTrue(
                    owners, f"{rel} belongs to no native target")
                for owner in owners:
                    self.assertTrue(
                        any(d in self.targets[owner]
                            for d in self.definitions),
                        f"{rel} references ToolboxDependencies but no "
                        f"definition file is in target {owner}")

    def test_live_member_exists_when_callers_use_it(self):
        uses_live = [rel for rel in self.referencing
                     if "ToolboxDependencies.live" in self.swift[rel]]
        for rel in uses_live:
            with self.subTest(file=rel):
                self.assertTrue(self.definitions,
                                "callers use .live but no definition "
                                "exists anywhere")
                self.assertTrue(
                    any(re.search(r"static\s+(?:let|var)\s+live\b",
                                  self.swift[d])
                        for d in self.definitions),
                    ".live is referenced but no definition provides it")


if __name__ == "__main__":
    unittest.main()
