#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Build a small, Foundation-only test target from exact Swift declarations."""
from pathlib import Path
import sys
from stage import ROOT, APP, BASE, block


def stage_portable(scratch):
    sources = scratch / "Sources/GestaltX"
    tests = scratch / "Tests/Portable"
    for path in (sources, tests):
        path.mkdir(parents=True)
    (scratch / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PortableUI", targets: [
    .target(name: "GestaltX"), .testTarget(name: "Portable", dependencies: ["GestaltX"])
])
""", encoding="utf-8")
    # Run the same deterministic plan as the app without any platform lookups.
    (sources / "InstalledGroupPlan.swift").write_text(
        "import Foundation\n" + block(ROOT / "Shared/InstalledAppGroups.swift",
                                      "struct InstalledGroupPlan:"),
        encoding="utf-8")
    (tests / "InstalledGroupPlanTests.swift").write_bytes(
        (ROOT / "tests/InstalledGroupPlanTests.swift").read_bytes())
    shared = ROOT / "Shared/SharedAppGroups.swift"
    locale = block(shared, "enum SharedLocalization {")
    core = (locale[:locale.index("    private static let isExtension")] +
            block(shared, "static func selection(in defaults:", "    ") +
            block(shared, "static func mirrorSelection(_ code: String, to mirrors:", "    ") + "}\n" +
            block(APP / "NetworkHub/NetworkHubProtectionView.swift", "struct NetworkHubEntry:"))
    (sources / "Rules.swift").write_text("import Foundation\n" + core, encoding="utf-8")
    (sources / "Input.swift").write_bytes((APP / "Signing/SigningFormInput.swift").read_bytes())
    # Exercise snapshot preservation and ownership without UIKit or device access.
    (sources / "PreferenceBackup.swift").write_bytes(
        (APP / "Facet/Core/PreferenceBackup.swift").read_bytes())
    (tests / "PreferenceBackupTests.swift").write_bytes(
        (ROOT / "tests/PreferenceBackupTests.swift").read_bytes())
    # Only stage the pure parser and history, never the device readers.
    diagnostics = (APP / "BatteryPowerDiagnostics.swift").read_text(encoding="utf-8")
    parser = diagnostics[diagnostics.index("struct AdapterPDProfile:"):
                         diagnostics.index("/// Runtime dlsym reader")]
    history = diagnostics[diagnostics.index("struct BatteryPowerHistory:"):]
    (sources / "Battery.swift").write_text(
        "import Foundation\n" + block(APP / "PowerTelemetry.swift", "struct BatteryTelemetrySample:")
        + "\n" + parser + history, encoding="utf-8")
    (tests / "BatteryPowerTests.swift").write_bytes((ROOT / "tests/BatteryPowerTests.swift").read_bytes())
    selected = ["LanguagePreferenceTests", "NetworkHubEntryTests", "ImportFormTests"]
    (tests / "PortableTests.swift").write_text("import Foundation\nimport XCTest\n@testable import GestaltX\n" +
        "\n".join(block(BASE / "PresentationTests.swift", "final class " + name + ":") for name in selected),
        encoding="utf-8")


if __name__ == "__main__":
    stage_portable(Path(sys.argv[1]))
