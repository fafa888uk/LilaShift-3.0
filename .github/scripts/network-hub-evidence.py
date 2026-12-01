"""Generate Network Hub build evidence after the existing IPA verifier."""

import json
import re
import sys
from pathlib import Path

out = Path(sys.argv[1])
manifest = json.loads((out / "build-manifest.json").read_text())
result = json.loads((out / "test-results.json").read_text())
simulator = json.loads((out / "SIMULATOR-BUILD-INFO.json").read_text())
if simulator["source_commit"] != manifest["source_commit"]:
    raise SystemExit("The IPA and simulator evidence refer to different source commits")
pins = manifest["package_pins"]
yams = next(pin for pin in pins if pin["identity"] == "yams")
components = [
    {
        "type": "library",
        "name": pin["identity"],
        "version": pin["state"].get("version") or pin["state"]["revision"],
        "externalReferences": [{"type": "vcs", "url": pin["location"]}],
        "properties": [{"name": "lilashift:git:revision", "value": pin["state"]["revision"]}],
        "scope": "required" if pin["identity"] in {"yams", "zipfoundation"} else "excluded",
    }
    for pin in pins
]
components.extend([
    {
        "type": "library", "name": "LibYAML", "version": yams["state"]["revision"],
        "description": "Snapshot included in Yams",
        "licenses": [{"license": {"id": "MIT"}}],
    },
    {
        "type": "library", "name": "idevice-ffi",
        "version": re.search(r'^PIN="([a-f0-9]{40})"$',
                             Path(".github/scripts/build-idevice-xcframework.sh").read_text(), re.MULTILINE)[1],
        "description": "Existing patched IDevice artifact. See the source checkout, third-party notices and DVT build instructions.",
    },
])
for component in components:
    if component["name"] in {"yams", "zipfoundation"}:
        component["licenses"] = [{"license": {"id": "MIT"}}]
sbom = {
    "bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
    "metadata": {"component": {
        "type": "application", "name": manifest["app"], "version": manifest["marketing_version"],
        "licenses": [{"license": {"id": "GPL-3.0-only"}}],
    }},
    "components": components,
}
(out / "SBOM.json").write_text(json.dumps(sbom, indent=2) + "\n")
(out / "BUILD-INFO.json").write_text(json.dumps(manifest, indent=2) + "\n")
passed, failed, skipped = (result[name] for name in ("passedTests", "failedTests", "skippedTests"))
if not passed or failed:
    raise SystemExit("The XCResult must record a passing iOS test run")
(out / "TEST-REPORT.md").write_text(
    "# Network Hub basic compatibility beta\n\n"
    f"- Commit `{manifest['source_commit']}`\n"
    f"- [CI evidence]({manifest['workflow_run_url']})\n"
    f"- iOS simulator XCTest passed {passed}, failed {failed}, skipped {skipped}\n"
    f"- Simulator ran with {simulator['xcode_version'].splitlines()[0]} on {simulator['runner_architecture']}\n"
    f"- IPA packaged with {manifest['xcode_version'].splitlines()[0]}\n"
    "- Network Hub Swift package tests passed in the workflow prerequisite.\n"
    "- iPhone installation and full VPN signing and routing await device testing.\n"
)
