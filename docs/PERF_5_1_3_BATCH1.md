# LilaShift 5.1.3 — performance batch 1 (in progress)

Branch: fafa/lilashift-5.1.3-perf · PR #28 · Base: 5.1.2 (f4a9638)

Real-device feedback on 5.1.2: install OK, DVT pairing OK,
scrolling lists/pages drops frames, IPA Security Audit page blank.

Batch 1 changes:
- GlassCardModifier: content cards use regular (non-interactive)
  glass on iOS 26+. Interactive glass recomputes continuously and
  is the prime suspect for scroll frame drops; static appearance
  is unchanged.
- HomeDiagnosticsDetailPage: the List-rooted IPAAuditView is now
  hosted directly instead of inside a ScrollView, which collapsed
  it to zero height and rendered the page blank on device.
- PerformanceMonitor: samples are capped at 512 per label
  (oldest dropped); previously unbounded. New regression test
  covers the cap.

CI note (2026-12-01): the first PR #28 runs for Tests / Build /
SwiftLint were cancelled while queued for a macOS runner
(no runner assigned, zero steps executed) — not code failures.
This file also serves as the re-trigger for those workflows.
