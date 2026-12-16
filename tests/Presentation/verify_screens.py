#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Require the selected suites, original journeys and actual simulator evidence."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess


JOURNEYS = (
    "testCustomHomeShortcutReturnsToTheSingleNetworkRoot",
    "testLocalPreferenceCopyCanBeSavedReviewedAndKept",
)
TABS = {"home", "tools", "network", "studio", "profile"}
PAGES = TABS | {"settings", "preferences", "device"}
TABLET = {"ipad-" + key for key in PAGES}
PHONE = PAGES | {"flow-" + key for key in TABS} | {
    "flow-tools-search", "flow-returned-to-subscriptions", "flow-studio-import",
    "flow-preferences-identical", "flow-preferences-actions", "flow-preferences-confirm",
    "gallery-import", "artwork-detail", "about", "privacy", "notice", "intro",
    "network-tools", "subscriptions", "network-backup-error",
    "small-home", "accessible-tools", "large-profile", "tablet-width-studio",
}
MODES = ("all", "focus", "phone", "ipad")


def selection(explicit=None):
    selected = explicit or os.environ.get("AURORA_SUITE")
    if selected is None:
        selected = Path(__file__).with_name("suite.txt").read_text(encoding="utf-8").strip()
    if selected not in MODES:
        raise ValueError(f"Unknown suite: {selected!r}")
    return selected


def verify_video(path):
    if not path.is_file() or path.stat().st_size < 12000:
        raise ValueError(f"Missing journey recording: {path.name}")
    # Parse the finalized container, not just its filename. A zero-frame or
    # interrupted recording is not acceptable evidence.
    subprocess.run(["xcrun", "swift", "-", str(path)], input="""
import AVFoundation
import Foundation
let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments.last!))
let tracks = try await asset.loadTracks(withMediaType: .video)
let duration = try await asset.load(.duration).seconds
guard !tracks.isEmpty, duration.isFinite, duration > 0 else { exit(1) }
print("Verified video, seconds:", duration)
""", text=True, check=True, timeout=90)


def check(folder, suite, sha):
    if (folder / "source.txt").read_text().strip() != sha:
        raise ValueError(f"Different source in {folder.name}")
    simulator = (folder / "simulator.txt").read_text().strip()
    if not re.fullmatch(r"[a-fA-F0-9-]{36}", simulator):
        raise ValueError("Missing simulator identity")
    summary = json.loads((folder / "summary.json").read_bytes())
    model = "iPad" if suite == "ipad" else "iPhone"
    configs = summary["devicesAndConfigurations"]
    if len(configs) != 1:
        raise ValueError(f"Expected one simulator for {model}")
    device = configs[0]["device"]
    if (device["platform"] != "iOS Simulator" or device["osVersion"] != "26.5"
            or not device["modelName"].startswith(model)):
        raise ValueError(f"Unexpected device for {model} results")
    if (summary["result"] != "Passed" or summary["failedTests"] or summary["skippedTests"]
            or not summary["passedTests"] or summary["passedTests"] != summary["totalTestCount"]
            or summary.get("testFailures")):
        raise ValueError(f"{model} did not pass every selected test")
    count = summary["totalTestCount"]
    if suite == "focus" and count != 2:
        raise ValueError("Each focused run must execute exactly two original journeys")
    if suite == "phone" and count < 254:
        raise ValueError("iPhone selected fewer than 254 baseline tests")
    cases = json.dumps(json.loads((folder / "tests.json").read_bytes()))
    required_cases = {
        "focus": JOURNEYS,
        "phone": (*JOURNEYS, "testNetworkRetainsItsPageAfterTabSwitchAndBackground"),
        "ipad": ("testFiveTabScreensAndPreferenceDetails",),
    }
    for case in required_cases[suite]:
        if case not in cases:
            raise ValueError(f"Missing required case {case}")
    shots = set()
    attachments = folder / "attachments"
    manifest = json.loads((attachments / "manifest.json").read_bytes())
    if not manifest:
        raise ValueError(f"No exported attachments for {suite}")
    for case in manifest:
        for entry in case["attachments"]:
            name = entry["suggestedHumanReadableName"]
            if not name.startswith("LilaShift-") or not name.endswith(".png"):
                continue
            key = re.split(r"_\d+_", name.removeprefix("LilaShift-").removesuffix(".png"), maxsplit=1)[0]
            file = attachments / entry["exportedFileName"]
            if (file.resolve().parent != attachments.resolve() or file.is_symlink() or not file.is_file()
                    or file.stat().st_size < 12000):
                raise ValueError(f"Missing simulator PNG for {key}")
            with file.open("rb") as stream:
                if stream.read(8) != b"\x89PNG\r\n\x1a\n":
                    raise ValueError(f"Invalid simulator PNG for {key}")
            shots.add(key)
    if suite == "focus":
        verify_video(folder / "journeys.mov")
    else:
        required = TABLET if suite == "ipad" else PHONE
        if missing := required - shots:
            raise ValueError(f"{model} is missing captures: {sorted(missing)}")
    print(folder.name, device["modelName"], count, "tests,", len(shots), "simulator captures", sha)
    return simulator.lower()


def verify(root, mode, sha):
    if mode not in MODES or not re.fullmatch("[a-f0-9]{40}", sha):
        raise ValueError("Invalid suite or source SHA")
    if mode in ("all", "focus"):
        devices = [check(root / f"focus-{i}", "focus", sha) for i in (1, 2, 3)]
        if len(set(devices)) != 3:
            raise ValueError("Focused attempts reused simulator state")
    if mode in ("all", "phone"):
        check(root, "phone", sha)
    if mode in ("all", "ipad"):
        check(root / "ipad", "ipad", sha)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", type=Path)
    parser.add_argument("suite", nargs="?", choices=MODES)
    parser.add_argument("--print-mode", action="store_true")
    args = parser.parse_args()
    mode = selection(args.suite)
    if args.print_mode:
        print(mode)
    elif args.root is not None:
        sha = os.environ.get("GITHUB_SHA") or subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
        verify(args.root, mode, sha)
    else:
        parser.error("An evidence directory is required")
