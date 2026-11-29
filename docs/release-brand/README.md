# FAFA / Lila · Release branding kit

This kit renders bilingual release descriptions and ten original SVG covers. A Release edit updates **title and body only**. It neither creates a release nor uploads, replaces, rebuilds, or deletes packages.

## Generate future release copy

From this directory, use Node.js 22 or later:

    node release-copy.mjs future facts.json RELEASE_NOTES.md

Pass explicit facts from the build and acceptance records. Required keys are `repo`, `tag`, `version`, `commit`, `channel`, `acceptance`, `highlights`, `added`, `refinements`, `compatibility`, `tests`, and `notices`. Each section is an array of Chinese/English pairs; `notices` is one pair. Optional `build` is a string. Optional `assets` gives GitHub download URLs, byte counts, and `sha256:` digests; optional `coverCommit` points at the exact checked-in covers in the LilaShift-3.0 repository. Use the output after the existing quality gates and pass it to your existing Release workflow as the notes file. This repository does not enable or change workflows as part of the branding update.

## Existing releases

With the verified account snapshot from the delivery folder, generate copy locally and inspect the output before editing:

    node release-copy.mjs generate github-release-baseline.json generated COVER_COMMIT

After GitHub CLI authentication with appropriate repository permission, edit only an explicit existing release:

    node release-copy.mjs apply github-release-baseline.json LilaShift-3.0 v5.0.0-merge COVER_COMMIT

The editor aborts if the original wording, channel, tag, or assets changed. It re-reads the updated release to verify the result. Do not put credentials in facts files, command arguments, or commits. See `example-lilashift-facts.json` for the input format.
