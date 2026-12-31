import unittest
import xml.etree.ElementTree as ET
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class LilaShiftWorkspaceTests(unittest.TestCase):
    def test_workspace_opens_the_app_with_the_project_dependency_pins(self):
        workspace = ROOT / "LilaShift.xcworkspace"
        references = ET.parse(workspace / "contents.xcworkspacedata").findall("./FileRef")
        self.assertEqual([ref.get("location") for ref in references], ["group:GestaltX.xcodeproj"])

        project = ROOT / "GestaltX.xcodeproj"
        self.assertTrue((project / "project.pbxproj").is_file())
        lock = Path("xcshareddata/swiftpm/Package.resolved")
        self.assertEqual(
            (workspace / lock).read_bytes(),
            (project / "project.xcworkspace" / lock).read_bytes(),
        )


if __name__ == "__main__":
    unittest.main()
