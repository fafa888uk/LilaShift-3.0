# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000004 write-path EPERM repair.

Field reports (build 60000002, personal-certificate signings):
the one-tap unlock staged fine — every read landed (region CH,
eSIM unconfigured, AI 0/7) — and then "Apply to device" died
with "Could not open the device file for writing (errno=1)".
The same device model on the same iOS with the same class of
certificate wrote successfully for another tester: whether the
splork race lands writable is partly chance, and LilaShift's
own Swift layer turned that chance into a coin flip per step:

1. `acquireLiveAccess` reported success for any handle >= 0.
   The GX layer records at grant time whether the granted scope
   actually leaves the cache directory writable
   (`cachesWritable` in its diagnostics) — the Swift layer never
   looked, so a read-capable-only handle was waved through to
   the write, whose `open(O_RDWR)` the kernel refused (EPERM).
2. One apply ran three-plus separate acquisitions (probe,
   pre-write backup, commit — plus the commit's own write-gate
   probe), each acquiring and releasing its own lease. The race
   state one lease landed was never guaranteed to still be in
   force when the write lease opened the file.
3. `DevicePlistWriter.WriteError.openFailed` was thrown from
   three different stages (lstat pre-check, fstat descriptor
   check, open itself) with one shared sentence, so a field
   report could not say which stage refused.

The repair, all in LilaShift's Swift layer (the GX C layer and
the writer's five safeguards are untouched):

- `DeviceAccessProvider.acquireWritableLiveAccess`: acquire,
  then prove writability — GX `cachesWritable` as the primary
  judge on the D-layer route, an `access(W_OK)` measurement
  under the held lease as the fallback — releasing and
  re-acquiring within the same call, bounded at
  `writableAcquireMaxAttempts` attempts. Total failure records
  the failure with the diagnostics evidence (route, canRace,
  cachesWritable, errno) through the existing recorded-failure
  channel and throws that text.
- `GestaltFileStore.withWriteLease`: one writability-verified
  lease spans a whole apply (write verdict, pre-write backup,
  commit, readback). The store's per-call `withAccess` joins a
  held lease instead of taking a second one, and the commit's
  write-permission check accepts the verified lease instead of
  re-probing with a different one. Stores constructed without
  the verified acquisition keep the previous behaviour.
- The writer's open failures are split per stage
  (`precheckFailed` / `openFailed` / `descriptorCheckFailed`),
  each with its own localized message.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "LilaShift" / "GestaltManager.swift"
DOCUMENT = ROOT / "LilaShift" / "GestaltDocument.swift"
WRITER = ROOT / "LilaShift" / "DevicePlistWriter.swift"
WRITER_TESTS = ROOT / "tests" / "DevicePlistWriterTests.swift"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "LilaShift" / "Localizable.xcstrings"
LOCALIZATION = ROOT / "localization"

NOT_WRITABLE_KEY = ("Access was granted but the MobileGestalt cache is "
                    "not writable, so the write was stopped before it "
                    "started.")
PRECHECK_KEY = ("Could not inspect the device file before writing "
                "(pre-check failed, errno=%d).")
OPEN_KEY = ("Could not open the device file for writing "
            "(open failed, errno=%d).")
DESCRIPTOR_KEY = ("Could not verify the opened device file "
                  "(descriptor check failed, errno=%d).")
NEW_KEYS = [NOT_WRITABLE_KEY, PRECHECK_KEY, OPEN_KEY, DESCRIPTOR_KEY]
ALL_LOCALES = {"en", "es", "fa", "ja", "ko", "ru", "vi",
               "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"}


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class WritableAcquisitionTests(unittest.TestCase):
    def test_verified_acquisition_retries_within_bounds(self):
        manager = read(MANAGER)
        acquire = body(manager,
                       "static func acquireWritableLiveAccess() throws -> Int64",
                       "private static func writabilityVerdict")
        # Bounded retry policy, stated as constants.
        self.assertIn("static let writableAcquireMaxAttempts = 3", manager)
        self.assertIn("static let writableAcquireRetryDelay: TimeInterval = 0.3",
                      manager)
        # Each round takes the one upstream acquisition, then
        # proves writability before the handle may leave.
        self.assertIn("let handle = try acquireLiveAccess()", acquire)
        self.assertIn("let verdict = writabilityVerdict(target: target)", acquire)
        self.assertIn("if verdict.writable { return handle }", acquire)
        # A granted-but-not-writable handle is released before
        # the retry, never handed to a caller.
        self.assertIn("releaseLiveAccess(handle)", acquire)
        self.assertLess(acquire.index("if verdict.writable { return handle }"),
                        acquire.index("releaseLiveAccess(handle)"))
        # The retry waits briefly and stops at the bound.
        self.assertIn("Thread.sleep(forTimeInterval: writableAcquireRetryDelay)",
                      acquire)
        self.assertIn("attempt >= writableAcquireMaxAttempts", acquire)
        # Total failure is recorded with evidence and thrown as
        # the recorded user-facing text, not a bare errno.
        self.assertIn("recordLiveReadFailure(key, detail: detail)", acquire)
        self.assertIn('"' + NOT_WRITABLE_KEY + '"', acquire)
        self.assertIn("throw GestaltFailure(lastLiveReadFailureText ?? key)",
                      acquire)

    def test_writability_verdict_judges(self):
        manager = read(MANAGER)
        verdict = body(manager,
                       "private static func writabilityVerdict",
                       "static func publicProfile")
        # Primary judge: the GX layer's own cachesWritable,
        # read from its diagnostics.
        self.assertIn("GXMGTokenAccess.diagnostics()", verdict)
        self.assertIn('diagnostics["cachesWritable"] as? Bool', verdict)
        # The diagnostics are only trusted for a D-layer grant:
        # the route provenance is checked first.
        self.assertIn("let viaDLayer = lastGrantedRouteIsDLayer", verdict)
        self.assertLess(verdict.index("let viaDLayer = lastGrantedRouteIsDLayer"),
                        verdict.index("GXMGTokenAccess.diagnostics()"))
        # Fallback judge: access(W_OK) on the cache directory
        # under the held lease, with the errno kept as evidence.
        # Fully qualified: DeviceAccessProvider has a static
        # `access()` of its own, so the bare POSIX name does not
        # resolve (60000004 compile fix).
        self.assertIn("_DarwinFoundation3.access(ptr, W_OK)", verdict)
        self.assertIn("accessErrno = errno", verdict)
        # The evidence names the diagnostics fields a signing or
        # race problem is pinpointed from.
        for field in ("parentRoute=", "canRace=", "cachesWritable="):
            self.assertIn(field, verdict)

    def test_grant_route_provenance_is_recorded(self):
        manager = read(MANAGER)
        acquire = body(manager,
                       "static func acquireLiveAccess() throws -> Int64",
                       "// MARK: - Splork D-layer fallback (GXMGTokenAccess)")
        # Reset before the legacy lease loop, set when the
        # D-layer fallback grants.
        self.assertIn("lastGrantedRouteIsDLayer = false", acquire)
        self.assertIn("lastGrantedRouteIsDLayer = true", acquire)
        self.assertLess(acquire.index("lastGrantedRouteIsDLayer = false"),
                        acquire.index("lastGrantedRouteIsDLayer = true"))


class SingleLeaseTests(unittest.TestCase):
    def test_store_holds_one_verified_lease_for_apply(self):
        document = read(DOCUMENT)
        # The verified write acquisition is injectable and the
        # plain acquisition remains the fallback.
        self.assertIn("acquireForWrite: (@Sendable () throws -> Int64)? = nil",
                      document)
        self.assertIn("self.acquireForWrite = acquireForWrite ?? acquire",
                      document)
        self.assertIn("self.writeAcquireIsVerified = acquireForWrite != nil",
                      document)
        scope = body(document,
                     "func withWriteLease",
                     "private func requireDeviceWritePermission")
        # One acquisition for the scope, released only when the
        # scope ends; a nested scope joins instead of acquiring.
        # 60000009 (D-03): the enter/exit bookkeeping moved into
        # beginWriteLease/endWriteLease so the sync `commit` can
        # hold the same scope through withWriteLeaseSync; the
        # nested-scope join is beginWriteLease returning nil.
        self.assertIn("if leaseHoldCount > 0 { return nil }", scope)
        self.assertIn("let handle = try beginWriteLease()", scope)
        self.assertIn("defer { endWriteLease(handle) }", scope)
        self.assertIn("func withWriteLeaseSync", scope)
        self.assertIn("handle = try acquireForWrite()", scope)
        self.assertIn("leaseHoldCount = 1", scope)
        self.assertIn("heldLeaseVerifiedWritable = writeAcquireIsVerified",
                      scope)
        self.assertIn("access.release(handle)", scope)
        # The scope is entered before the operation runs.
        self.assertLess(scope.index("let handle = try beginWriteLease()"),
                        scope.index("return try await operation()"))

    def test_per_call_access_joins_a_held_lease(self):
        document = read(DOCUMENT)
        with_access = body(document,
                           "private func withAccess",
                           "func withWriteLease")
        # The join check comes first: under a held lease the
        # per-call path runs the operation directly and never
        # takes a second lease.
        self.assertIn("if leaseHoldCount > 0", with_access)
        self.assertLess(with_access.index("if leaseHoldCount > 0"),
                        with_access.index("access.withAccess(operation)"))

    def test_write_permission_check_accepts_the_verified_lease(self):
        document = read(DOCUMENT)
        gate = body(document,
                    "private func requireDeviceWritePermission",
                    "func loadDevice()")
        # Under the verified lease the acquisition is the
        # verdict; the probe fallback stays for every other path.
        self.assertIn("if leaseHoldCount > 0 && heldLeaseVerifiedWritable { return }",
                      gate)
        self.assertIn("guard mayWriteDevice() else", gate)
        self.assertLess(gate.index("heldLeaseVerifiedWritable { return }"),
                        gate.index("guard mayWriteDevice() else"))

    def test_manager_wires_verified_acquire_and_apply_scope(self):
        manager = read(MANAGER)
        # Production store construction injects the verified
        # acquisition.
        self.assertIn("acquireForWrite: { try DeviceAccessProvider.acquireWritableLiveAccess() }",
                      manager)
        apply_body = body(manager,
                          "func apply() async",
                          "func backup() async")
        # Backup and commit run inside the one lease scope, in
        # that order.
        self.assertIn("try await files.withWriteLease", apply_body)
        self.assertLess(apply_body.index("files.withWriteLease"),
                        apply_body.index("BackupEngine.createPreWriteBackup"))
        self.assertLess(apply_body.index("BackupEngine.createPreWriteBackup"),
                        apply_body.index("files.commit("))


class WriterFailureSplitTests(unittest.TestCase):
    def test_each_stage_has_its_own_error_case(self):
        writer = read(WRITER)
        for case in ("case precheckFailed(Int32)",
                     "case openFailed(Int32)",
                     "case descriptorCheckFailed(Int32)"):
            self.assertIn(case, writer)
        # lstat pre-check stage.
        self.assertIn("throw WriteError.precheckFailed(preStatErrno)", writer)
        # fstat descriptor-check stage.
        self.assertIn("throw WriteError.descriptorCheckFailed(errno)", writer)
        # open() itself, including the injected-open seam.
        self.assertIn("throw WriteError.openFailed(capturedErrno)", writer)
        self.assertIn("throw WriteError.openFailed(EACCES)", writer)
        # The one shared sentence that hid the stage is gone.
        self.assertNotIn("Could not open the device file for writing (errno=",
                         writer)

    def test_each_stage_has_its_own_localized_message(self):
        writer = read(WRITER)
        for key in (PRECHECK_KEY, OPEN_KEY, DESCRIPTOR_KEY):
            self.assertIn('L("' + key + '")', writer)

    def test_swift_tests_follow_the_split(self):
        tests = read(WRITER_TESTS)
        # A missing file fails the lstat pre-check now; the
        # injected open failure still reports the open stage.
        self.assertIn(".precheckFailed(ENOENT)", tests)
        self.assertIn(".openFailed(EACCES)", tests)


class LocalizationTests(unittest.TestCase):
    def test_new_keys_exist_in_every_locale(self):
        catalog = json.loads(read(CATALOG))
        generator = read(GENERATOR)
        for key in NEW_KEYS:
            # Generator carries the en source and the zh-Hans
            # translation on one line.
            self.assertIn(key + "\t", generator)
            entry = catalog["strings"][key]
            locales = entry["localizations"]
            self.assertEqual(set(locales), ALL_LOCALES, key)
            zh = locales["zh-Hans"]["stringUnit"]["value"]
            self.assertIn(key + "\t" + zh, generator)
            # Every file-based locale agrees with the catalog.
            for locale in ALL_LOCALES - {"en", "zh-Hans"}:
                data = json.loads(read(LOCALIZATION / f"{locale}.json"))
                self.assertEqual(data[key],
                                 locales[locale]["stringUnit"]["value"],
                                 f"{locale}: {key}")


if __name__ == "__main__":
    unittest.main()
