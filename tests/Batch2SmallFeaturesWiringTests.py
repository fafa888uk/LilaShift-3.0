# SPDX-License-Identifier: GPL-3.0-only
"""Wiring pins for roadmap batch 2 items 17 and 18.

Item 17 (battery depth): the diagnostics already read cycle
count and the raw/design capacities behind the health ratio;
the completion exposes the capacities themselves on the page
and accumulates an on-device daily health trend.
Item 18 (photo privacy): a new FunTools page whose engine
inspects EXIF GPS and produces a location-stripped COPY —
the original is never modified — registered through the same
footprint as the other fun pages.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Batch2SmallFeaturesWiringTests(unittest.TestCase):
    def test_battery_capacities_exposed_and_trend_recorded(self):
        diagnostics = read("GestaltX/BatteryPowerDiagnostics.swift")
        view = read("GestaltX/BatteryPowerView.swift")
        self.assertIn("var fullChargeCapacityMilliampHours: Int?", diagnostics)
        self.assertIn("var designCapacityMilliampHours: Int?", diagnostics)
        self.assertIn('reading.fullChargeCapacityMilliampHours = rawMax', diagnostics)
        self.assertIn("enum BatteryHealthHistory", diagnostics)
        self.assertIn("static func record(_ reading: BatteryPowerReading", diagnostics)
        self.assertIn("BatteryHealthHistory.record(value)", view)
        self.assertIn("实际容量 / 设计容量", view)
        self.assertIn("健康趋势（每日一条，仅存本机）", view)

    def test_photo_privacy_engine_strips_only_gps_and_never_writes_original(self):
        view = read("GestaltX/FunTools/PhotoPrivacyView.swift")
        self.assertIn("enum PhotoPrivacyEngine", view)
        self.assertIn("kCGImagePropertyGPSDictionary", view)
        self.assertIn("properties.removeValue(forKey: kCGImagePropertyGPSDictionary as String)", view)
        self.assertIn("static func stripLocation(from data: Data) -> Data?", view)
        # Verification is by read-back through the same inspector.
        self.assertIn("cleanedVerified = PhotoPrivacyEngine.inspect(cleaned)?.hasLocation == false", view)
        # Saving goes through an asset-creation request (a new
        # library item); there is no in-place edit of the source.
        self.assertIn("PHAssetCreationRequest.forAsset()", view)

    def test_device_inspection_assembles_only_existing_readers(self):
        view = read("GestaltX/FunTools/DeviceInspectionView.swift")
        self.assertIn("enum DeviceInspectionAssembler", view)
        self.assertIn("LilaDeviceIdentity.current", view)
        self.assertIn("DeviceDiagnosticsReader.read(screen: nil)", view)
        self.assertIn("BatteryPowerReader.read()", view)
        self.assertIn("LiveGestaltProbe.queryString(GestaltKeys.regionCode)", view)
        self.assertIn("ChangeRecordStore(", view)
        # The change list is LilaShift's own records only; the
        # page must say it does not detect other tools' changes.
        self.assertIn("does not claim to detect other tools' changes", view)
        self.assertIn("ImageRenderer(content: InspectionReportCard", view)

    def test_device_inspection_page_registered_like_other_fun_pages(self):
        self.assertIn("case funDeviceInspection", read("GestaltX/AuroraDestination.swift"))
        self.assertIn("case .funDeviceInspection: FunDeviceInspectionView()",
                      read("GestaltX/AuroraClassicPageHost.swift"))
        catalog = read("GestaltX/FeatureCatalog.swift")
        self.assertIn('page(id: "page.funDeviceInspection"', catalog)
        self.assertIn('"Device Inspection Report"', catalog)
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        self.assertIn('"page.funDeviceInspection": return', registry)
        self.assertIn('"page.funDeviceInspection",', registry)
        self.assertIn('"page.funDeviceInspection"]',
                      read("GestaltX/AuroraToolDirectory.swift"))

    def test_live_photo_maker_builds_a_real_pair_and_verifies_subtype(self):
        view = read("GestaltX/FunTools/LivePhotoMakerView.swift")
        self.assertIn("enum LivePhotoMaker", view)
        # Both halves carry the SAME content identifier.
        self.assertIn("apple:ContentIdentifier", view)
        self.assertIn("com.apple.quicktime.content.identifier", view)
        self.assertIn("kCGImagePropertyXMPData", view)
        self.assertIn("AVAssetImageGenerator", view)
        self.assertIn("addResource(with: .pairedVideo", view)
        # Success is only claimed after the saved asset reads
        # back with the Live Photo subtype.
        self.assertIn("saved.mediaSubtypes.contains(.photoLive)", view)
        self.assertIn("case notLiveAfterSave", view)

    def test_live_photo_maker_page_registered_like_other_fun_pages(self):
        self.assertIn("case funLivePhotoMaker", read("GestaltX/AuroraDestination.swift"))
        self.assertIn("case .funLivePhotoMaker: FunLivePhotoMakerView()",
                      read("GestaltX/AuroraClassicPageHost.swift"))
        catalog = read("GestaltX/FeatureCatalog.swift")
        self.assertIn('page(id: "page.funLivePhotoMaker"', catalog)
        self.assertIn('"Video to Live Photo"', catalog)
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        self.assertIn('"page.funLivePhotoMaker": return', registry)
        self.assertIn('"page.funLivePhotoMaker",', registry)
        self.assertIn('"page.funLivePhotoMaker", "page.homeOrganizer"',
                      read("GestaltX/AuroraToolDirectory.swift"))

    def test_photo_privacy_page_registered_like_other_fun_pages(self):
        self.assertIn("case funPhotoPrivacy", read("GestaltX/AuroraDestination.swift"))
        self.assertIn("case .funPhotoPrivacy: FunPhotoPrivacyView()",
                      read("GestaltX/AuroraClassicPageHost.swift"))
        catalog = read("GestaltX/FeatureCatalog.swift")
        self.assertIn('page(id: "page.funPhotoPrivacy"', catalog)
        self.assertIn('"Photo Privacy Cleaner"', catalog)
        registry = read("GestaltX/AuroraFeatureRegistry.swift")
        self.assertIn('"page.funPhotoPrivacy": return', registry)
        self.assertIn('"page.funPhotoPrivacy",', registry)
        self.assertIn('"page.funPhotoPrivacy", "page.funLivePhotoMaker"',
                      read("GestaltX/AuroraToolDirectory.swift"))


if __name__ == "__main__":
    unittest.main()
