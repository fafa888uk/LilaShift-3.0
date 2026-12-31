#!/usr/bin/env bash
# Build the IDevice.xcframework for the DVT engine (CI entry point).
#
# The DVT Swift code does `import IDevice`, but the xcframework is a
# build artifact that is deliberately NOT committed (see
# LilaShift/DVTPort/FFI/README.md, "Build or buy": CI-built is the
# recommended option). Every CI job that runs xcodebuild must run
# this script first; without it the build fails with
# "Unable to resolve module dependency: 'IDevice'" (Tests #543).
#
# Idempotent: if a valid xcframework is already present (restored
# from the actions/cache step in the calling workflow, keyed on the
# idevice pin), the script verifies it and exits 0 without
# rebuilding. A cache miss pays the full build: Rust toolchain +
# cbindgen 0.29.0 + three release targets of idevice-ffi, which can
# take 15-25 minutes on a first run — the calling jobs carry a
# 60-minute timeout for that reason.
#
# Usage: bash .github/scripts/build-idevice-xcframework.sh
# Exit codes: 0 = xcframework present and verified; 1 = missing tool
# or build/verification failure.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

FFI_DIR="LilaShift/DVTPort/FFI"
XCFRAMEWORK="$FFI_DIR/IDevice.xcframework"
PIN="c8fff6d7fb2690eaeb591ce510754effa7b1e19b"

verify_xcframework() {
  # A usable xcframework needs the module map plus a static library
  # for the device slice and at least one simulator slice. The
  # library file is libidevice_ffi.a (library-style xcframework:
  # no .framework bundle), so the check is by extension, not name.
  # The two simulator targets are lipo-merged into one fat library
  # by build-xcframework.sh before xcodebuild creates the single
  # ios-arm64_x86_64-simulator slice, so the simulator check is a
  # wildcard, not a fixed directory name.
  [ -d "$XCFRAMEWORK" ] || return 1
  find "$XCFRAMEWORK" -name module.modulemap | grep -q . || return 1
  find "$XCFRAMEWORK/ios-arm64" -name '*.a' 2>/dev/null | grep -q . || return 1
  find "$XCFRAMEWORK" -path '*simulator*' -name '*.a' 2>/dev/null | grep -q . || return 1
  # NOTE (fix7, Tests #554): the module map must be the plain-module
  # + umbrella-header form (`module IDevice { umbrella header
  # "IDeviceFFI.h" export * }`) and the header it names must sit
  # next to it in every slice. The `framework module` form made
  # Xcode copy the map into the build products dir and fail to
  # find the umbrella header there, so a cached xcframework in
  # that form must be rejected here (and rebuilt), never silently
  # reused. (The umbrella-header form itself is NOT what fixes
  # the #554 type errors — OpaquePointer in the Swift code does;
  # see DVTFFI.swift. This check only pins one known-good shape.)
  local map
  local found_map=0
  while IFS= read -r map; do
    found_map=1
    if grep -q "framework module" "$map"; then return 1; fi
    if ! grep -q "^module IDevice" "$map"; then return 1; fi
    if ! grep -q 'umbrella header "IDeviceFFI.h"' "$map"; then return 1; fi
    if [ ! -f "$(dirname "$map")/IDeviceFFI.h" ]; then return 1; fi
    # NOTE (fix16, Tests #573): the actions/cache key is pin-only,
    # so a cached xcframework built before fix14 passes every
    # structural check above yet its header lacks the split
    # pairable-host declarations (and its .a lacks the local
    # pairable_host_set_setup_code symbol) — Swift then fails
    # with "cannot find 'pairable_host_*' in scope". Reject a
    # cached header that lacks the split API so it is rebuilt
    # instead of silently reused. (The cache key bump v3->v4 in
    # the calling workflows is the primary fix; this check is
    # the backstop for any future header/patch change that
    # forgets a bump.)
    if ! grep -q "pairable_host_prepare" "$(dirname "$map")/IDeviceFFI.h"; then return 1; fi
    if ! grep -q "pairable_host_set_setup_code" "$(dirname "$map")/IDeviceFFI.h"; then return 1; fi
    # NOTE (install pipeline, 2026-12-10): same backstop for the
    # afc + installation_proxy subset added to the checked-in
    # header by task 20261210-1536. The cache key is pin-only, so
    # a framework built before those features were enabled passes
    # every check above yet lacks the symbols; reject it here so
    # it is rebuilt instead of silently reused.
    if ! grep -q "afc_client_connect_rsd" "$(dirname "$map")/IDeviceFFI.h"; then return 1; fi
    if ! grep -q "installation_proxy_connect_rsd" "$(dirname "$map")/IDeviceFFI.h"; then return 1; fi
  done < <(find "$XCFRAMEWORK" -name module.modulemap)
  [ "$found_map" -eq 1 ] || return 1
  return 0
}

if verify_xcframework; then
  echo "IDevice.xcframework already present and verified; skipping build."
  exit 0
fi

echo "IDevice.xcframework missing or incomplete; building (pin $PIN)..."

# Rust toolchain: the macOS runners used by CI normally ship rustup,
# but install it when cargo is absent so the step also works on a
# bare runner.
if ! command -v cargo >/dev/null 2>&1; then
  echo "cargo not found; installing Rust via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
  # shellcheck disable=SC1091
  source "$HOME/.cargo/env"
fi
export PATH="$HOME/.cargo/bin:$PATH"

# iOS targets required by build-xcframework.sh. NOTE (fix3,
# Tests #546): the triple `x86_64-apple-ios-sim` does NOT exist
# in the Rust distribution — rustup fails with "toolchain
# 'stable-aarch64-apple-darwin' does not support target
# 'x86_64-apple-ios-sim'". The Intel simulator slice is built
# from the `x86_64-apple-ios` triple, which Rust itself documents
# as the Intel simulator target; upstream's justfile does the
# same (apple-build recipe). Verified against the live stable
# distribution manifest: the iOS triples are aarch64-apple-ios,
# aarch64-apple-ios-macabi, aarch64-apple-ios-sim,
# x86_64-apple-ios and x86_64-apple-ios-macabi.
IOS_TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios)
# Install explicitly for the stable toolchain and verify each
# target landed. A missing target must fail HERE, loudly, with
# diagnostics — not later as a cryptic cargo error.
if ! rustup target add --toolchain stable "${IOS_TARGETS[@]}"; then
  echo "error: rustup target add failed; diagnostics:" >&2
  rustup show >&2 || true
  rustc --version >&2 || true
  echo "retrying once after reinstalling the stable toolchain..." >&2
  rustup toolchain install stable || exit 1
  rustup target add --toolchain stable "${IOS_TARGETS[@]}" || exit 1
fi
for target in "${IOS_TARGETS[@]}"; do
  if ! rustup target list --toolchain stable --installed | sed 's/ (installed)$//' | grep -qx "$target"; then
    echo "error: iOS target $target is not installed after rustup target add" >&2
    rustup show >&2 || true
    exit 1
  fi
done

# cbindgen 0.29.0, the version build-xcframework.sh regenerates the
# header with. Install only when absent or a different version.
if ! command -v cbindgen >/dev/null 2>&1 || ! cbindgen --version 2>/dev/null | grep -q ' 0\.29\.0'; then
  echo "installing cbindgen 0.29.0..."
  cargo install cbindgen --version 0.29.0 --locked
fi

for tool in git cargo rustc cbindgen xcodebuild lipo; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "error: missing required tool: $tool" >&2
    exit 1
  fi
done

bash "$FFI_DIR/build-xcframework.sh"

if ! verify_xcframework; then
  echo "error: build-xcframework.sh finished but $XCFRAMEWORK failed verification" >&2
  exit 1
fi

echo "IDevice.xcframework built and verified."
