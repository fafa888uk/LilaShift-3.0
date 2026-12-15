#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Fail the view checks if a filtered run selected zero tests or the wrong device."""

import json
from pathlib import Path
import re
import sys


def check(folder: Path, *, tablet: bool) -> None:
    summary = json.loads((folder / "summary.json").read_bytes())
    model = "iPad" if tablet else "iPhone"
    configs = summary["devicesAndConfigurations"]
    if len(configs) != 1:
        raise ValueError(f"Expected one simulator for {model}")
    device = configs[0]["device"]
    if (device["platform"] != "iOS Simulator" or device["osVersion"] != "26.5"
            or not device["modelName"].startswith(model)):
        raise ValueError(f"Unexpected device for {model} results")
    if (summary["result"] != "Passed" or summary["failedTests"] or summary["skippedTests"]
            or not summary["passedTests"] or summary["passedTests"] != summary["totalTestCount"]):
        raise ValueError(f"{model} did not pass every selected test")
    required_count = 1 if tablet else 246
    if summary["totalTestCount"] < required_count:
        raise ValueError(f"{model} selected fewer than {required_count} baseline tests")
    shots = set()
    attachments = folder / "attachments"
    for case in json.loads((attachments / "manifest.json").read_bytes()):
        for entry in case["attachments"]:
            name = entry["suggestedHumanReadableName"]
            if not name.startswith("LilaShift-") or not name.endswith(".png"):
                continue
            key = re.split(r"_\d+_", name.removeprefix("LilaShift-"), maxsplit=1)[0]
            file = attachments / entry["exportedFileName"]
            if (file.resolve().parent != attachments.resolve() or not file.is_file()
                    or file.stat().st_size < 12000 or file.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n"):
                raise ValueError(f"Missing or invalid simulator PNG for {key}")
            shots.add(key)
    tabs = ("home", "tools", "network", "studio", "profile")
    required = {("ipad-" if tablet else "flow-") + key for key in tabs}
    if tablet:
        required.update(("ipad-preferences", "ipad-settings", "ipad-device"))
    else:
        required.update(("flow-tools-search", "flow-returned-to-subscriptions", "flow-studio-import",
                         "flow-preferences-identical", "flow-preferences-confirm", "artwork-detail",
                         "accessible-tools", "network-backup-error", "small-home", "large-profile"))
    if missing := required - shots:
        raise ValueError(f"{model} is missing captures: {sorted(missing)}")
    print(device["modelName"], summary["passedTests"], "tests,", len(shots), "simulator captures")


if __name__ == "__main__":
    root = Path(sys.argv[1])
    mode = sys.argv[2] if len(sys.argv) > 2 else Path(__file__).with_name("suite.txt").read_text().strip() if Path(__file__).with_name("suite.txt").exists() else "all"
    if mode in ("all", "phone"):
        check(root, tablet=False)
    if mode in ("all", "ipad"):
        check(root / "ipad", tablet=True)
