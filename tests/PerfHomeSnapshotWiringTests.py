"""Wiring checks for PERF-AUDIT P1-1 (home invalidation).

Two mechanisms: the session log lives in its own observable
store so appends no longer republish the shared manager, and
modifiedValuesReport is memoized on the snapshot.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
MGR = (ROOT / "GestaltX" / "GestaltManager.swift").read_text(encoding="utf-8")


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class PerfHomeSnapshotTests(unittest.TestCase):
    def test_log_store_is_separate_from_manager(self):
        self.assertIn("final class GestaltSessionLog: ObservableObject", MGR)
        self.assertIn("let sessionLog = GestaltSessionLog()", MGR)
        self.assertIn("var logs: [String] { sessionLog.lines }", MGR)
        self.assertNotIn("@Published private(set) var logs", MGR)
        self.assertIn("sessionLog.append(", MGR)

    def test_log_surfaces_observe_the_store(self):
        self.assertIn("SessionLogPage(store: model.sessionLog", read("GestaltX/SessionLogView.swift"))
        self.assertIn("SessionLogPeek(store: model.sessionLog", read("GestaltX/DiagnosticsExpansionViews.swift"))
        self.assertIn("ApplyProgressCard(", read("GestaltX/ChangeReviewView.swift"))
        self.assertIn("store: model.sessionLog", read("GestaltX/ChangeReviewView.swift"))
        self.assertIn("StructuredLogContent(store: model.sessionLog", read("GestaltX/StructuredLogViews.swift"))

    def test_modified_report_is_memoized_on_snapshot(self):
        self.assertIn("didSet { modifiedReportCache = nil }", MGR)
        self.assertIn("private var modifiedReportCache: ModifiedValuesReport?", MGR)
        self.assertIn("if let modifiedReportCache { return modifiedReportCache }", MGR)


if __name__ == "__main__":
    unittest.main()
