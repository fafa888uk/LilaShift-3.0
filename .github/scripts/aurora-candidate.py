#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Emit validated GitHub Actions outputs from the checked-out Aurora candidate."""

import json
from pathlib import Path
import re


def read_candidate(root):
    cfg = json.loads((root / "Configuration/AuroraCandidate.json").read_text(encoding="utf-8"))
    version, build = cfg["version"], cfg["build"]
    if (cfg["channel"] != "development"
            or not isinstance(version, str) or not re.fullmatch(r"6\.[0-9]+(?:\.[0-9]+)?", version)
            or not isinstance(build, str) or not re.fullmatch(r"600[0-9]{5}", build)
            or int(build) <= 60000000):
        raise ValueError("Expected a 6.x development candidate")

    project = (root / "LilaShift.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    for setting, value in (("MARKETING_VERSION", version), ("CURRENT_PROJECT_VERSION", build)):
        entries = re.findall(rf"^\s*{setting}\s*=\s*([^;]+);", project, re.M)
        if entries != [value, value]:
            raise ValueError(f"Expected two {setting} entries matching {value}, found {entries}")
    return version, build


if __name__ == "__main__":
    try:
        version, build = read_candidate(Path(__file__).resolve().parents[2])
    except (OSError, KeyError, TypeError, ValueError) as error:
        raise SystemExit(f"Invalid Aurora candidate: {error}") from error
    print(f"version={version}")
    print(f"build={build}")
