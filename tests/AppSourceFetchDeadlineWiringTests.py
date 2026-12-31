#!/usr/bin/env python3
"""App-source fetch chain: bounded stages, real deadlines, detailed errors.

Field report (58000061, 2026-12-22): the 91Sign source
(https://apt.91ios.fun/appstore) sat on "Loading source…" and
eventually failed with a generic "network request failed" line.

Server-side evidence gathered the same evening: the origin
answers HTTP 200 with the full 2,164,462-byte body for every
User-Agent (including the app's own "LilaShift/5.8.0 (58000061)"),
so there is no UA discrimination, no TLS failure and no redirect
trap — the server is simply slow (TTFB 2–7 s, ~200 KB/s). The
on-device failure was a transport stall/timeout whose URLError
code the app threw away.

These tests pin the four fixes:
1. catalog downloads use their own short budget (30 s stall /
   60 s total) instead of inheriting the 600 s IPA branch;
2. the parse deadline is a real race (DeadlineGate) that resumes
   the caller even when the synchronous parser never observes
   cancellation — the old task-group race could not preempt it;
3. transport failures surface the stage and the URLError code,
   and non-200 answers surface the HTTP status;
4. every refresh exit path clears the loading flag, and the
   loading row offers a cancel action wired to the task.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CENTER = (ROOT / "LilaShift/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")
DEADLINE = (ROOT / "LilaShift/AsyncWorkDeadline.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "LilaShift/AppStore/AppSourceView.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class CatalogBudgetTests(unittest.TestCase):
    def test_catalog_timeouts_are_short_and_explicit(self):
        self.assertIn("static let catalogRequestTimeout: TimeInterval = 30", CENTER)
        self.assertIn("static let catalogResourceTimeout: TimeInterval = 60", CENTER)

    def test_fetch_catalog_passes_its_own_budget(self):
        fetch = body_of(CENTER, "func fetchCatalog", "private static func parseWithDeadline")
        self.assertIn("requestTimeout: Self.catalogRequestTimeout", fetch)
        self.assertIn("resourceTimeout: Self.catalogResourceTimeout", fetch)

    def test_ipa_download_keeps_default_budget(self):
        # fetchIPA must still call download without the catalog
        # budget (defaults: 25 s stall / size-based resource cap).
        ipa = body_of(CENTER, "func fetchIPA", "func discard(_ url: URL)")
        self.assertIn("download(url, maximum: 1 << 30)", ipa)


class ParseDeadlineRaceTests(unittest.TestCase):
    def test_no_task_group_race_remains(self):
        self.assertNotIn("withThrowingTaskGroup(of: AppSourceCatalog.self)", CENTER)
        self.assertNotIn("group.next()!", CENTER)

    def test_deadline_gate_race_is_used(self):
        parse = body_of(CENTER, "private static func parseWithDeadline",
                        "static func runWithDeadline")
        self.assertIn("runWithDeadline(seconds: parseDeadlineSeconds", parse)
        self.assertIn("timeoutIssue: .parseTimeout", parse)

    def test_gate_resumes_exactly_once(self):
        self.assertIn("try await AsyncWorkDeadline.run(seconds: Double(seconds), timeout: timeoutIssue)", CENTER)
        self.assertIn("let gate = DeadlineGate<T>()", DEADLINE)
        self.assertIn("gate.expire(with: CancellationError())", DEADLINE)
        self.assertIn("gate.expire(with: timeout)", DEADLINE)
        gate = body_of(DEADLINE, "private final class DeadlineGate", "enum AsyncWorkDeadline")
        self.assertIn("func complete(with result: Result<T, Error>)", gate)
        self.assertIn("func expire(with error: Error)", gate)
        self.assertIn("task?.cancel()", gate)


class DetailedErrorTests(unittest.TestCase):
    def test_non_200_surfaces_http_status(self):
        self.assertIn("throw AppSourceIssue.httpStatus(http.statusCode)", CENTER)
        self.assertIn("case httpStatus(Int)", CENTER)
        self.assertIn("源服务器返回 HTTP \\(status)", CENTER)

    def test_url_error_keeps_code_and_stage(self):
        self.assertIn("case let urlError as URLError:", CENTER)
        self.assertIn("return describe(urlError)", CENTER)
        describe = body_of(CENTER, "static func describe(_ error: URLError)",
                           "/// Bounded HTTPS downloads")
        self.assertIn("error.code.rawValue", describe)
        for code in (".timedOut", ".cannotFindHost", ".dnsLookupFailed",
                     ".cannotConnectToHost", ".networkConnectionLost",
                     ".secureConnectionFailed"):
            self.assertIn(code, describe)


class CancelAndStateTests(unittest.TestCase):
    def test_refresh_registers_task_and_clears_on_all_paths(self):
        refresh = body_of(CENTER, "func refreshSource", "func cancelRefresh")
        self.assertIn("refreshTasks[subscription.id] = task", refresh)
        defer = refresh.index("defer {")
        self.assertIn("loadingSources.remove(subscription.id)", refresh[defer:])
        self.assertIn("refreshTasks[subscription.id] = nil", refresh[defer:])

    def test_cancel_refresh_cancels_the_task(self):
        cancel = body_of(CENTER, "func cancelRefresh", "func refreshAllSources")
        self.assertIn("refreshTasks[subscription.id]?.cancel()", cancel)

    def test_view_offers_cancel_while_loading(self):
        self.assertGreaterEqual(VIEW.count("center.cancelRefresh(subscription)"), 2)
        self.assertIn("appSource.cancelRefresh.", VIEW)


if __name__ == "__main__":
    unittest.main()
