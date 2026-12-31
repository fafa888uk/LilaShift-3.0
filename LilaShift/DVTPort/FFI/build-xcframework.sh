#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
#
# build-xcframework.sh — build IDevice.xcframework for LilaShift DVT.
#
# WHAT IT DOES
#   1. Clones jkcoxson/idevice at the pinned commit into a scratch
#      directory (outside this repo) and verifies the commit SHA.
#   2. Builds the upstream `ffi` crate (`idevice-ffi` v0.1.68) as a
#      static library for iOS device + iOS simulator, with the DVT
#      feature set from the DVT audit (remote_pairing + rsd + xpc +
#      dvt + location_simulation + core_device_proxy +
#      tunnel_tcp_stack + tcp + ring, plus obfuscate).
#   3. Regenerates the C header with cbindgen 0.29.0 and diffs it
#      against the checked-in LilaShift/DVTPort/FFI/IDeviceFFI.h
#      (subset diff: the generated header is a superset; only the
#      declarations present in the checked-in copy are compared,
#      plus a check that no checked-in declaration is missing).
#   4. Reports (does not fail on) the upstream debug-log sites
#      that would print pairing material at Debug level, as a
#      reminder that production MUST initialise the logger at
#      error level only (see DVTLogger.swift).
#   5. Assembles IDevice.xcframework (device + simulator slices)
#      with a plain module map so Swift can `import IDevice`,
#      and installs it to LilaShift/DVTPort/FFI/IDevice.xcframework.
#
# RUNS ON: macOS only (needs Xcode + a Rust toolchain with the
# iOS targets installed). It CANNOT run on the Linux CI/dev VM.
# It is a maintainer/CI script, not part of the app build: the
# app target links the already-built xcframework (wired by the
# validator in project.pbxproj). Re-run it only when the pin
# changes; the pin is fixed unless a new audit justifies moving it.
#
# USAGE:
#   ./build-xcframework.sh [--no-install] [--scratch DIR]
#   --no-install   build + verify, but do not copy the result
#                  into LilaShift/DVTPort/FFI/
#   --scratch DIR  scratch directory (default: a mktemp dir)
#
# EXIT CODES: 0 success; 1 wrong platform / missing tool /
# pin mismatch / build failure / header diff / xcframework
# verification failure.

set -eu

PIN="c8fff6d7fb2690eaeb591ce510754effa7b1e19b"
UPSTREAM="https://github.com/jkcoxson/idevice.git"
CRATE_VERSION="0.1.68"
# DVT feature set (audit §2.4). `tunnel_tcp_stack` already pulls
# in core_device_proxy / rsd / remote_pairing; they are listed
# explicitly so a future feature-graph change cannot silently
# drop a path LilaShift depends on. `ring` (not `aws-lc`) avoids
# the AWS-LC iOS/macabi build problem.
# `afc` + `installation_proxy` were added 2026-12-10 for the
# on-device install pipeline (task 20261210-1536): AFC staging
# upload plus InstallationProxy install/upgrade/lookup over the
# same RSD adapter. Only the reviewed subset in IDeviceFFI.h may
# be called from Swift.
FEATURES="remote_pairing,rsd,xpc,dvt,location_simulation,core_device_proxy,tunnel_tcp_stack,tcp,ring,obfuscate,afc,installation_proxy"
IPHONEOS_DEPLOYMENT_TARGET="17.0"
# LilaShift is iOS-only: device + simulator slices. Upstream's
# own recipe builds six targets (adding macOS / Mac Catalyst);
# those slices are intentionally omitted here.
# NOTE (fix3, Tests #546): `x86_64-apple-ios-sim` is NOT a real
# Rust target — the Rust distribution has no such triple
# (rustup: "does not support target"). The Intel simulator
# slice is built from `x86_64-apple-ios`, which Rust documents
# as the Intel simulator target and which upstream's justfile
# (apple-build recipe) uses for the same slice.
TARGETS="aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios"

REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
FFI_DIR="$REPO_ROOT/LilaShift/DVTPort/FFI"
CHECKED_IN_HEADER="$FFI_DIR/IDeviceFFI.h"
INSTALL=1
SCRATCH=""

while [ $# -gt 0 ]; do
    case "$1" in
        --no-install) INSTALL=0; shift ;;
        --scratch) SCRATCH="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 1 ;;
    esac
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "error: this script runs on macOS only (needs Xcode + iOS Rust targets)" >&2
    exit 1
fi

for tool in git cargo rustc rustup cbindgen xcodebuild lipo; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: missing required tool: $tool" >&2
        exit 1
    fi
done

if [ -z "$SCRATCH" ]; then
    SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/lilashift-idevice-build.XXXXXX")"
    CREATED_SCRATCH=1
else
    CREATED_SCRATCH=0
    mkdir -p "$SCRATCH"
fi
trap 'if [ "${CREATED_SCRATCH:-0}" = "1" ]; then rm -rf "$SCRATCH"; fi' EXIT INT TERM

echo "== cloning idevice @ $PIN into $SCRATCH =="
git clone --quiet "$UPSTREAM" "$SCRATCH/idevice"
cd "$SCRATCH/idevice"
git checkout --quiet "$PIN"
ACTUAL="$(git rev-parse HEAD)"
if [ "$ACTUAL" != "$PIN" ]; then
    echo "error: pin mismatch: checked out $ACTUAL, expected $PIN" >&2
    exit 1
fi
echo "pin verified: $ACTUAL"

echo "== applying LilaShift FFI patches (fix14: preset setup code) =="
# fix14 (5.1.1): upstream at the pin draws the 6-digit setup code only
# after the device connects and sends M1, but the user must hold the
# code BEFORE leaving the app for Settings — so the code is preset
# through `pairable_host_set_setup_code` (see
# LilaShift/DVTPort/FFI/patches/idevice-fix14-preset-code.patch and
# FFI/README.md). The patch is applied to the pinned tree only, after
# the pin check above, and must apply cleanly or the build fails here.
PATCH_FILE="$FFI_DIR/patches/idevice-fix14-preset-code.patch"
if [ ! -f "$PATCH_FILE" ]; then
    echo "error: missing FFI patch: $PATCH_FILE" >&2
    exit 1
fi
if ! git apply --check "$PATCH_FILE"; then
    echo "error: FFI patch does not apply cleanly to pin $PIN" >&2
    exit 1
fi
git apply "$PATCH_FILE"
echo "patch applied: $PATCH_FILE"

echo "== upstream debug-log report (informational; production uses error level only) =="
# These two sites print pairing material at Debug level in the
# pinned library. The mitigation is the log LEVEL (error only),
# not editing upstream. The report exists so a pin move that
# adds more such sites is noticed during review.
grep -rn "debug!" idevice/src/remote_pairing/rp_pairing_file.rs idevice/src/remote_pairing/mod.rs || true

echo "== building idevice-ffi $CRATE_VERSION (features: $FEATURES) =="
export IPHONEOS_DEPLOYMENT_TARGET
# Install one iOS target for the stable toolchain and verify it
# landed (fix3, Tests #546). The old form,
# `rustup target add "$target" >/dev/null 2>&1 || true`,
# swallowed a failed install and only surfaced later as a
# cryptic cargo error ("does not support target"). A missing
# target now fails here, with diagnostics, after one retry
# behind a fresh stable toolchain install.
ensure_ios_target() {
    _target="$1"
    if rustup target add --toolchain stable "$_target"; then
        if rustup target list --toolchain stable --installed | sed 's/ (installed)$//' | grep -qx "$_target"; then
            return 0
        fi
        echo "error: iOS target $_target is not installed after rustup target add" >&2
    else
        echo "error: rustup target add failed for $_target; retrying once after reinstalling stable..." >&2
    fi
    rustup show >&2 || true
    rustc --version >&2 || true
    rustup toolchain install stable || return 1
    rustup target add --toolchain stable "$_target" || return 1
    if rustup target list --toolchain stable --installed | sed 's/ (installed)$//' | grep -qx "$_target"; then
        return 0
    fi
    echo "error: iOS target $_target is still not installed after retry" >&2
    return 1
}
for target in $TARGETS; do
    ensure_ios_target "$target"
    echo "-- target $target"
    (cd ffi && cargo build --release --target "$target" --features "$FEATURES")
done

echo "== regenerating C header with cbindgen 0.29.0 =="
(cd ffi && cbindgen --config "$FFI_DIR/cbindgen.toml" --crate idevice-ffi --output "$SCRATCH/idevice-ffi-generated.h")
echo "== diffing generated header against the checked-in subset =="
# The generated header is a superset of the checked-in copy.
# Check 1: every declaration in the checked-in copy must appear
# verbatim in the generated header (function/type names).
# Check 2: the checked-in file must not contain a declaration
# the generated header lacks. A full textual diff would always
# fail (superset), so the check is name-by-name.
FAIL=0
for name in $(grep -oE '(rp_pairing_file_[a-z_]+|rppairing_[a-z_]+|pairable_host_[a-z_]+|tunnel_create_rppairing|remote_server_[a-z_]+|location_simulation_[a-z_]+|rsd_[a-z_]+|adapter_free|idevice_[a-z_]+|afc_[a-z_]+|installation_proxy_[a-z_]+)' "$CHECKED_IN_HEADER" | sort -u); do
    if ! grep -q "$name" "$SCRATCH/idevice-ffi-generated.h"; then
        echo "error: checked-in declaration '$name' is missing from the regenerated header" >&2
        FAIL=1
    fi
done
if [ "$FAIL" -ne 0 ]; then exit 1; fi
echo "header subset check passed"

echo "== verifying built libraries =="
# NOTE (fix5, Tests #550): `ffi` is a workspace member (upstream
# root Cargo.toml: members = ["ffi", "idevice", "tests", "tools"]),
# so cargo places artifacts in the WORKSPACE ROOT target dir,
# not ffi/target/. The old ffi/target/<triple>/release/... paths
# never existed; xcodebuild rejected the first one with
# "error: the path does not point to a valid library:
# .../idevice/ffi/target/aarch64-apple-ios/release/libidevice_ffi.a"
# even though all three cargo builds had Finished. Verify each
# library exists and `lipo -info` reports the expected
# architecture before assembling, so a missing or wrong-arch
# library fails here with a loud message (plus a listing of the
# actual target directory) instead of a truncated xcodebuild error.
DEVICE_LIB="target/aarch64-apple-ios/release/libidevice_ffi.a"
SIM_ARM_LIB="target/aarch64-apple-ios-sim/release/libidevice_ffi.a"
SIM_X86_LIB="target/x86_64-apple-ios/release/libidevice_ffi.a"
check_lib() {
    _lib="$1"
    _arch="$2"
    if [ ! -f "$_lib" ]; then
        echo "error: expected library missing: $_lib" >&2
        echo "target directory contents:" >&2
        ls -R target 2>&1 | head -50 >&2 || true
        exit 1
    fi
    _info="$(lipo -info "$_lib")"
    echo "$_lib: $_info"
    # Match the architecture list only, not the whole line: the
    # line also contains the file path, and the path itself holds
    # the target triple (e.g. x86_64-apple-ios), which would make
    # a naive substring match pass regardless of the real arch.
    # Single-arch form: "... is architecture: arm64";
    # fat form: "Architectures in the fat file: ... are: arm64 x86_64".
    _arches="$(printf '%s' "$_info" | sed -e 's/.*architecture: //' -e 's/.*are: //')"
    case " $_arches " in
        *" $_arch "*) ;;
        *)
            echo "error: $_lib does not contain expected architecture $_arch (has: $_arches)" >&2
            exit 1
            ;;
    esac
}
check_lib "$DEVICE_LIB" "arm64"
check_lib "$SIM_ARM_LIB" "arm64"
check_lib "$SIM_X86_LIB" "x86_64"

echo "== merging simulator slices =="
# Upstream's justfile (xcframework recipe) lipo-merges the two
# simulator slices into one fat library and passes a single
# -library for the simulator platform; do the same instead of
# passing two same-platform libraries to xcodebuild.
SIM_FAT_LIB="$SCRATCH/idevice-ios-sim.a"
rm -f "$SIM_FAT_LIB"
lipo -create -output "$SIM_FAT_LIB" "$SIM_ARM_LIB" "$SIM_X86_LIB"
SIM_INFO="$(lipo -info "$SIM_FAT_LIB")"
echo "$SIM_FAT_LIB: $SIM_INFO"
# Same path-vs-arch caution as check_lib: match the arch list only.
SIM_ARCHES="$(printf '%s' "$SIM_INFO" | sed -e 's/.*architecture: //' -e 's/.*are: //')"
# Word-match both arches (a case pattern on the joined string
# cannot express "arm64 and x86_64 in either order" without
# tripping on the single space shared between the two words).
_has_arm64=0
_has_x86_64=0
for _a in $SIM_ARCHES; do
    case "$_a" in
        arm64) _has_arm64=1 ;;
        x86_64) _has_x86_64=1 ;;
    esac
done
if [ "$_has_arm64" -ne 1 ] || [ "$_has_x86_64" -ne 1 ]; then
    echo "error: merged simulator library lacks an expected architecture (has: $SIM_ARCHES)" >&2
    exit 1
fi

echo "== assembling IDevice.xcframework =="
HEADERS_DIR="$SCRATCH/headers"
mkdir -p "$HEADERS_DIR"
cp "$CHECKED_IN_HEADER" "$HEADERS_DIR/IDeviceFFI.h"
# Module map so Swift can `import IDevice`. xcodebuild does not
# reliably generate one for `-library` xcframeworks, so the
# script writes it explicitly and verifies it afterwards.
# NOTE (fix7, Tests #554): this is a plain `module` with an
# `umbrella header` directive — the canonical form for a
# library xcframework (cf. sqlite3's module map). The fix6 form
# (plain `module` + `header`, copied from upstream's
# swift/include/module.modulemap) built the module, but the
# opaque handle typedefs were still invisible to Swift; the
# real fix for that is OpaquePointer in the Swift code (see
# DVTFFI.swift), not the map form — Clang's docs give `header`
# and `umbrella header` the same standing for a single header
# (both contribute its declarations to the module), and the SDL
# precedent (Swift Forums #28265) shows opaque typedefs stay
# invisible even under an umbrella header. The map form is
# changed here only to match the canonical library form, so
# there is exactly one known-good shape to reason about. What
# must NEVER come back is `framework module` (Tests #552): it
# made Xcode copy the map into Build/Products/.../include/ and
# then fail to find the umbrella header next to the copy
# ("module.modulemap:2:21: error: umbrella header 'IDeviceFFI.h'
# not found"), so `import IDevice` failed in all four DVT Swift
# files. The verify step below rejects `framework module`.
cat > "$HEADERS_DIR/module.modulemap" <<'EOF'
module IDevice {
    umbrella header "IDeviceFFI.h"
    export *
}
EOF

XCFRAMEWORK="$SCRATCH/IDevice.xcframework"
rm -rf "$XCFRAMEWORK"
# The Intel slice is built from the `x86_64-apple-ios` triple:
# there is no `x86_64-apple-ios-sim` triple in the Rust
# distribution (fix3, Tests #546). The simulator slice is the
# lipo-merged fat library built above (fix5, Tests #550), the
# same shape as upstream's justfile xcframework recipe.
# shellcheck disable=SC2086
xcodebuild -create-xcframework \
    -library "$DEVICE_LIB" \
    -headers "$HEADERS_DIR" \
    -library "$SIM_FAT_LIB" \
    -headers "$HEADERS_DIR" \
    -output "$XCFRAMEWORK"

echo "== verifying xcframework =="
if [ ! -f "$XCFRAMEWORK/ios-arm64/IDevice.framework/module.modulemap" ] && \
   [ ! -f "$XCFRAMEWORK/ios-arm64/IDevice.framework/Modules/module.modulemap" ] && \
   [ ! -f "$XCFRAMEWORK/ios-arm64/Headers/module.modulemap" ]; then
    # Library-style xcframeworks place headers at the slice root;
    # accept any of the layouts, but require the map to exist.
    if ! find "$XCFRAMEWORK" -name "module.modulemap" | grep -q .; then
        echo "error: no module.modulemap found in the built xcframework" >&2
        exit 1
    fi
fi
find "$XCFRAMEWORK" -name "module.modulemap" -print
# NOTE (fix7, Tests #554): the map must be the plain-module +
# umbrella-header form (see above) and the header it names must
# sit in the same directory in every slice; the old verify only
# checked that a map exists somewhere, so a map whose umbrella
# header was unresolvable passed here and only failed at test
# compile time.
for _map in $(find "$XCFRAMEWORK" -name "module.modulemap"); do
    if grep -q "framework module" "$_map"; then
        echo "error: $_map uses 'framework module'; library xcframeworks need plain 'module' (fix6)" >&2
        exit 1
    fi
    if ! grep -q 'umbrella header "IDeviceFFI.h"' "$_map"; then
        echo "error: $_map lacks 'umbrella header \"IDeviceFFI.h\"' (fix7)" >&2
        exit 1
    fi
    if [ ! -f "$(dirname "$_map")/IDeviceFFI.h" ]; then
        echo "error: IDeviceFFI.h missing next to $_map" >&2
        find "$XCFRAMEWORK" | sort >&2
        exit 1
    fi
    echo "verified: $(dirname "$_map")/IDeviceFFI.h present"
done
echo "slices:"
ls "$XCFRAMEWORK"

if [ "$INSTALL" = "1" ]; then
    echo "== installing to $FFI_DIR/IDevice.xcframework =="
    rm -rf "$FFI_DIR/IDevice.xcframework"
    cp -R "$XCFRAMEWORK" "$FFI_DIR/IDevice.xcframework"
    echo "installed. NOTE: the xcframework is a build artifact;"
    echo "whether to commit it or rebuild it in CI is the"
    echo "validator's decision (see FFI/README.md)."
fi

echo "== done =="
