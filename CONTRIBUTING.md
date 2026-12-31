# Contributing to LilaShift

紫序的文档、翻译、测试和代码都欢迎提交。大改动请先在 [社群](https://fafa888.uk/community/) 说明计划。涉及安全问题，请按 [安全报告流程](SECURITY.md) 私下联系维护者。

LilaShift (紫序) is an iPhone and iPad toolbox maintained by `@steam8871`. It started as the China Unlock enhanced version of [huamidev/GestaltX](https://github.com/huami1314/GestaltX) v1.0.7. The project is distributed under the **GNU General Public License v3.0**.

## Before you start

1. Read [docs/OPEN_SOURCE_REFERENCES.md](docs/OPEN_SOURCE_REFERENCES.md) and
   [docs/FEATURE_ORIGIN_MATRIX.md](docs/FEATURE_ORIGIN_MATRIX.md). Every
   feature has a recorded origin; every third-party project has a recorded
   license, relationship and evidence.
2. Read [SECURITY.md](SECURITY.md) before touching the write path, backups,
   plist import, or App Group handling.
3. Check [open pull requests](https://github.com/fafa888uk/LilaShift-3.0/pulls) for related changes.
4. For larger changes, discuss your plan with the maintainer through the [community](https://fafa888.uk/community/) before starting.

## License and attribution

- All contributions are licensed under **GPL-3.0**, the same as the project.
  By submitting, you agree your contribution is distributed under GPL-3.0.
- **Do not submit code from a source without a compatible license.**
  - AGPL-3.0 projects (e.g. Nugget, SideStore, LiveContainer, AltStore, mond)
    are **reference only**: study the design, do not port code.
  - Projects with **no license stated** (e.g. NeoSpring) must not be copied
    or adapted at all — the NeoSpring respring implementation was removed
    from this project for exactly this reason (2026-11-14).
  - MIT / BSD / LGPL / GPL-3.0 code may be used only with its license text
    and attribution preserved; record it in `docs/OPEN_SOURCE_REFERENCES.md`
    and `THIRD_PARTY_NOTICES.md`.
- New files that use or adapt third-party code must carry a copyright header
  (SPDX identifier + original source + modification notes), matching the
  convention already used in the 20 normalized files.
- After any change affecting attributions, licenses, or the app version, run
  `python3 scripts/check-licenses.py` — the Check Licenses workflow runs it
  on every IPA-building push and will fail the build otherwise. License
  consistency is also covered by `tests/ThirdPartyNoticesTests.py`.
- Do not remove or weaken existing attributions (huamidev/GestaltX,
  forcequitOS/worse_query, Kianuni/Erosion-CN, PoomSmart/MGKeys, and the rest
  listed in `THIRD_PARTY_NOTICES.md`).

## Branch and file names

Use a topic branch such as `fix/lilashift-home-layout`, `feat/lilashift-wallpaper-preview`, `docs/lilashift-install-guide`, or `chore/lilashift-site-assets`. Before retiring a branch, check its open pull requests, workflow references, and whether the target branch or release tag contains its last commit.

Use **紫序** in Chinese and **LilaShift** in English. Project-owned Swift filenames use PascalCase, for example `LilaShiftHomeView.swift`. Web and documentation assets use lowercase names such as `lilashift-mark.webp`. Keep standard filenames such as `README.md` and `LICENSE` discoverable. Preserve third-party attribution, signed manifests, application identifiers and URLs used by existing clients.

## How to contribute

1. Choose the base for the change. Start repository documentation and OTA data work from `main`. For an app fix, start from the affected release tag or the active application development branch. Open the pull request against the corresponding development or maintenance branch.
2. Make focused changes: one concern per pull request.
3. Follow the existing code style; SwiftLint runs on every PR to `main`
   (`.swiftlint.yml` — minimal rule set, only rules the current codebase
   already passes). Keep it green.
4. Add or update tests for behavior changes. The XCTest suite runs via the
   Run Swift Tests workflow (`.github/workflows/run-swift-tests.yml`); a
   green check there means the tests passed, not just that the app compiles.
   Snapshot references are recorded on the first CI run and must be committed
   in a follow-up — see `docs/SNAPSHOT_TESTING.md`.
5. Update docs in the same PR when behavior, compatibility, or install steps
   change. Check the [project page](README.md), [Chinese guide](README_ZH-CN.md),
   [English](README_EN.md) and [Japanese](README_JA.md) pages, the changelogs
   and the [documentation index](docs/README.md). Keep version-specific
   guides tied to the build they describe. Distinguish real-device results,
   simulator runs and checks still pending.
6. Do not commit secrets, certificates, provisioning profiles, or Apple IDs.
7. Open the pull request against the same branch you branched from, with a
   clear description: what changed, why, how it was tested, and what is
   still unverified.

## What will not be merged

- Code copied from a source without a verifiable compatible license.
- Changes that bypass CI, the license check, or the test suite.
- Changes that weaken backup integrity, write verification, restore safety,
  or plist-import validation.
- Changes that claim a feature works on hardware the device does not have,
  or that present staging / simulator results as real-device verification.
- Merges to `main` and releases are maintainer decisions; pre-releases are
  never published automatically (the Prepare Draft Release workflow creates
  drafts only).

## Release process (maintainers)

1. Bump the version with `python3 scripts/prepare-release.py --version X.Y.Z
   --write-project` and push it, so the IPA and the tag agree.
2. Dispatch the Prepare Draft Release workflow (`.github/workflows/prepare-release.yml`,
   manual dispatch only) with the PR list; it builds the IPA and creates a
   **DRAFT** GitHub Release. It never publishes and fails loudly if the tag
   already exists.
3. Fill the release notes from [the release template](docs/RELEASE_NOTES_TEMPLATE.md), verify the
   IPA SHA-256 against the release manifest, and mark any checks
   not performed as "unverified".
4. A human publishes the draft on GitHub. Pre-releases are marked
   **Pre-release** and are never called stable.

## Questions

For installation help and bug reports, see [Community and feedback](COMMUNITY.md). The Telegram channel is for announcements only. Report security concerns [privately](SECURITY.md).
