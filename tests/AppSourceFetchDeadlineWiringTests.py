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
CENTER = (ROOT / "GestaltX/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")
TRANSFER = (ROOT / "GestaltX/AppStore/AppPackageTransfer.swift").read_text(encoding="utf-8")
DOWNLOADER = (ROOT / "GestaltX/BoundedDownloader.swift").read_text(encoding="utf-8")
DEADLINE = (ROOT / "GestaltX/AsyncWorkDeadline.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/AppStore/AppSourceView.swift").read_text(encoding="utf-8")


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
        # Keep the global IPA size and wall-clock limits across attempts.
        ipa = body_of(CENTER, "func fetchIPA", "func discard(_ url: URL)")
        self.assertIn("transfer.fetch(version, retrying: retrying)", ipa)
        self.assertIn("static let maximum: Int64 = 1 << 30", TRANSFER)
        self.assertIn("static let resourceTimeout: TimeInterval = 600", TRANSFER)
        self.assertEqual(TRANSFER.count("let deadline = now() + Self.resourceTimeout"), 1)
        self.assertIn("min(deadline - now()", TRANSFER)
        self.assertIn("requestTimeout: min(stall, remaining)", TRANSFER)
        self.assertIn("resourceTimeout: remaining", TRANSFER)
        self.assertIn("timeoutInterval: budget.requestTimeout", DOWNLOADER)
        self.assertIn("config.timeoutIntervalForResource = budget.resourceTimeout", DOWNLOADER)
        self.assertNotIn("catalogResourceTimeout", TRANSFER)

    def test_package_retry_is_confined_to_transfer_and_precedes_inspection(self):
        ipa = body_of(CENTER, "func fetchIPA", "func discard(_ url: URL)")
        self.assertEqual(TRANSFER.count("await retrying()"), 1)
        self.assertEqual(TRANSFER.count("try await backoff()"), 1)
        self.assertIn("BoundedDownloader.shared.download(", TRANSFER)
        self.assertIn("validateURL: { request.allows($0) }", TRANSFER)
        self.assertIn("validateRedirect: validateURL", DOWNLOADER)
        self.assertIn("validateURL(final)", DOWNLOADER)
        self.assertIn("verifyDigest(file, expected: package.digest)", ipa)
        self.assertLess(ipa.index("verifyDigest("), ipa.index("DVTIPAPackageInspector.inspect("))
        self.assertIn("info.isFairPlayEncrypted", ipa)
        self.assertNotIn("SigningCenter", TRANSFER)
        install = body_of(CENTER, "func install(app:", "func confirmRename(")
        self.assertEqual(install.count("SigningCenter.shared.importIPA(file)"), 1)
        self.assertLess(install.index("downloadPackage("), install.index("importIPA("))

    def test_downloading_is_cancellable_before_signing(self):
        self.assertIn("center.cancelDownload(app.bundleIdentifier)", VIEW)
        self.assertIn("packageTask?.cancel()", CENTER)
        self.assertIn("defer { packageTask = nil }", CENTER)
        wrapper = body_of(CENTER, "private func downloadPackage(", "func install(app:")
        self.assertIn("onCancel: { task.cancel() }", wrapper)
        self.assertIn("guard !task.isCancelled, !Task.isCancelled", wrapper)
        self.assertIn("await reader.discard(file)", wrapper)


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
