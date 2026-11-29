#!/usr/bin/env bash
# Build the IDevice.xcframework for the DVT engine (CI entry point).
#
# The DVT Swift code does `import IDevice`, but the xcframework is a
# build artifact that is deliberately NOT committed (see
# GestaltX/DVTPort/FFI/README.md, "Build or buy": CI-built is the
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

FFI_DIR="GestaltX/DVTPort/FFI"
XCFRAMEWORK="$FFI_DIR/IDevice.xcframework"
PIN="c8fff6d7fb2690eaeb591ce510754effa7b1e19b"

verify_xcframework() {
  # A usable xcframework needs the module map plus a static library
  # for the device slice and at least one simulator slice. The
  # library file is libidevice_ffi.a (library-style xcframework:
  # no .framework bundle), so the check is by extension, not name.
  # The two simulator targets are merged by xcodebuild into one
  # ios-arm64_x86_64-simulator slice, so the simulator check is a
  # wildcard, not a fixed directory name.
  [ -d "$XCFRAMEWORK" ] || return 1
  find "$XCFRAMEWORK" -name module.modulemap | grep -q . || return 1
  find "$XCFRAMEWORK/ios-arm64" -name '*.a' 2>/dev/null | grep -q . || return 1
  find "$XCFRAMEWORK" -path '*simulator*' -name '*.a' 2>/dev/null | grep -q . || return 1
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

# iOS targets required by build-xcframework.sh (idempotent).
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios-sim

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
