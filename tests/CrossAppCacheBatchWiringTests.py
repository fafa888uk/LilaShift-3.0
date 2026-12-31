# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the Cross-App Cache Usage page scan.

Device report (58000061): the page spun forever and never produced
results. Root cause: W6CrossAppCacheView.measure() ran a single
W6CrossAppCacheStats.measureAll over EVERY installed app in one
detached task and published only when all of them finished; the
per-app measurement walks leased containers with no deadline
anywhere in the chain, so one blocked container (lease acquisition
can wait indefinitely on device) stalled the whole page with no
partial results, no progress and no way to stop.

These checks pin the batched arrangement (the same pattern as the
cache-clean page): fixed-size batches, a hard per-app timeout with
skipped apps counted, partial results published and re-sorted after
every batch, and a stop control that keeps partial results. They
also pin that the page stays read-only — statistics only, cleanup
lives on the cache-clean page.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "LilaShift" / "W6FileBrowser.swift"
VIEWS = ROOT / "LilaShift" / "W6FileBrowserViews.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def view_slice(source):
    start = source.index("struct W6CrossAppCacheView")
    return source[start:]


class CrossAppCacheBatchWiringTests(unittest.TestCase):
    def test_view_no_longer_runs_one_shot_measure_all(self):
        view = view_slice(read(VIEWS))
        self.assertNotIn("measureAll(apps:", view)

    def test_view_scans_in_batches_and_publishes_partials(self):
        view = view_slice(read(VIEWS))
        self.assertIn("batchSize", view)
        self.assertIn("scannedCount", view)
        # Partial results are merged and re-sorted per batch via
        # the shared comparator, not only at the end.
        self.assertIn("W6CrossAppCacheStats.sorted(collected)", view)

    def test_per_app_timeout_exists_and_skips_are_counted(self):
        engine = read(ENGINE)
        self.assertIn("static func measureWithTimeout", engine)
        self.assertIn("DispatchSemaphore", engine)
        view = view_slice(read(VIEWS))
        self.assertIn("measureWithTimeout", view)
        self.assertIn("perAppTimeout", view)
        self.assertIn("timedOutCount", view)
        # A timed-out app is recorded as unreachable (not measured),
        # never silently dropped or shown as zero cache.
        self.assertIn("W6CrossAppCacheStats.unreachableStat", view)

    def test_scan_is_stoppable_and_keeps_partials(self):
        view = view_slice(read(VIEWS))
        self.assertIn("scanGeneration", view)
        self.assertIn("func stopMeasure()", view)
        self.assertIn("scanStopped", view)

    def test_shared_sort_and_unreachable_helpers_exist(self):
        engine = read(ENGINE)
        self.assertIn("static func sorted(_ stats:", engine)
        self.assertIn("static func unreachableStat", engine)
        # measureAll keeps working for its existing callers/tests,
        # now via the shared comparator.
        self.assertIn("sorted(apps.map { measure(app: $0, osBuild: osBuild) })", engine)

    def test_page_stays_read_only(self):
        view = view_slice(read(VIEWS))
        self.assertIn("Statistics only. This page never deletes anything.", view)
        self.assertNotIn("CacheCleanEngine.clean", view)
        self.assertNotIn("removeItem", view)


if __name__ == "__main__":
    unittest.main()
