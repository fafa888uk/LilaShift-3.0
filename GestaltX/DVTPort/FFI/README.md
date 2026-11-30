<!-- SPDX-License-Identifier: GPL-3.0-only -->
# idevice FFI bridge — integration notes

## Decision

**Engine form: idevice FFI** (Rust static library + cbindgen C
header + `IDevice.xcframework`), following the audited baseline
(Locus / LocSim precedent, MIT). The alternative — a pure-Swift
re-implementation of RemoteXPC-over-HTTP/2 + DTX + SRP — was
rejected: SRP (G_3072) needs big-integer arithmetic with no
stdlib support, and RemoteXPC/DTX would be a from-scratch
protocol stack written blind (no Xcode, no device, no way to
test it). The FFI route reuses a tested, pinned implementation
and keeps LilaShift's own code to the session/state-machine
layer, which is unit-testable without hardware.

## Pin

- Upstream: `jkcoxson/idevice`
- Commit: `c8fff6d7fb2690eaeb591ce510754effa7b1e19b`
  (idevice-ffi v0.1.68). Verified by fetching that exact
  commit and reading `ffi/src/*.rs` (see `../DVT-NOTICE.md` for
  the per-function source locations).
- Features: `remote_pairing`, `rsd`, `xpc`, `dvt`,
  `location_simulation`, `core_device_proxy`,
  `tunnel_tcp_stack`, `tcp`, `ring`, `obfuscate`.
  (`aws-lc` excluded: iOS build problem, audit §2.4.)
- Do NOT float the pin: pre-0.2.0 every minor version may
  break the FFI surface.

## Files in this directory

| File | What it is |
|---|---|
| `IDeviceFFI.h` | Checked-in C declarations for the DVT path only, verified against the pinned `ffi/src/*.rs`. The authoritative header is cbindgen-generated at build time; CI diffs the two (see below). |
| `cbindgen.toml` | cbindgen 0.29.0 configuration used to regenerate the header. |
| `build-xcframework.sh` | macOS-only build script: clone at pin → verify SHA → build 3 iOS targets → regenerate header → subset-diff → assemble `IDevice.xcframework` with a module map → install. |
| `IDevice.xcframework/` | **Not present yet.** Built by `build-xcframework.sh` on a Mac; see "Build or buy" below. |

## How Swift consumes it

Swift files do `import IDevice`. The xcframework's module map
(`module IDevice { umbrella header "IDeviceFFI.h" export * }`)
is written by the build script into the headers directory, so
no bridging-header change is needed. It must stay a plain
`module` — the earlier `framework module` form broke the test
build (Tests #552: Xcode copied the map into the build
products directory and could not find the umbrella header next
to the copy); see `build-xcframework.sh` (fix6). The map form
changed in fix7 (Tests #554) from `header` to `umbrella
header` to match the canonical library-xcframework shape; the
#554 type errors themselves were fixed in the Swift code, not
by the map — the seven FFI handle types are opaque structs, so
Swift imports them as `OpaquePointer` and their names are not
visible in Swift at all (see `Core/DVTFFI.swift`). The two files that import
it are `Core/DVTFFI.swift` and `Core/DVTPairableHost.swift`;
all other engine files are pure Swift and compile (and test)
without the xcframework.

## Build or buy (validator decision)

The xcframework binary is deliberately NOT committed by this
implementer. Two options, validator picks one:

1. **CI-built (recommended):** a macOS CI job runs
   `GestaltX/DVTPort/FFI/build-xcframework.sh --no-install`
   (or with install into the workspace), then the app target
   links the produced xcframework. Keeps the repo free of a
   multi-MB binary and re-verifies the pin on every build.
   Requires the CI macOS runner to have a Rust toolchain with
   `aarch64-apple-ios`, `aarch64-apple-ios-sim` and
   `x86_64-apple-ios` targets + cbindgen 0.29.0. (There is no
   `x86_64-apple-ios-sim` triple in the Rust distribution; the
   `x86_64-apple-ios` triple is itself the Intel simulator
   target — fix3, Tests #546.)
2. **Committed binary:** run the script once on a Mac and
   commit `IDevice.xcframework/` (add a `.gitignore`
   exception decision; the script prints a reminder).
   Faster CI, but the binary can silently drift from the pin.

Either way the header subset check in the script must pass.

## Xcode wiring (validator — this implementer does not touch project.pbxproj)

1. Add `IDevice.xcframework` to the GestaltX app target
   (Embed: "Do Not Embed" — it is a static library; link only)
   and to the GestaltXTests target (tests link the app host;
   only needed if a test ever imports `IDevice` — currently
   none does).
2. Add `tests/DVTPortCoreTests.swift` to the GestaltXTests
   target (PBXBuildFile + PBXFileReference + Sources entry,
   following the `RelocPortCoreTests.swift` entries).
3. No new entitlement, capability, or Info.plist key is needed
   for the engine itself. (`LSApplicationQueriesSchemes` for
   `localdevvpn` and `NSLocalNetworkUsageDescription` belong to
   implementer two's VPN integration; the two `NSLocation*`
   descriptions are already in `Configuration/App-Info.plist`
   from the Reloc port.)
4. No bridging-header change.

## Log-redaction gate (build-time)

`build-xcframework.sh` prints the upstream `debug!` sites in
`idevice/src/remote_pairing/` that would log pairing material
at Debug level (verified at the pin: `rp_pairing_file.rs:92`
prints the whole pairing dictionary including the Ed25519
private key; `mod.rs:460` prints the SRP TLV exchange). The
mitigation is the log LEVEL, enforced in code by `DVTLogger`
(`Core/DVTLogger.swift`): production initialises the Rust
logger at error level with file logging disabled, and never
passes Debug/Trace. If a future pin adds more such sites, the
printed report makes it visible during review; the level
itself is what keeps secrets out of logs.

## Known FFI gaps (recorded, not worked around silently)

- **G-1 — accept regenerates host identity.** `pairable_host_accept[_with_options]`
  generates a fresh `RpPairingFile` and fresh `alt_irk` on
  every call and takes no existing identity as input. The
  audit's "alt_irk must persist across runs" therefore cannot
  be fully satisfied through FFI v0.1.68: the returned pairing
  file + host alt_irk are persisted immediately, and the
  steady-state path is pair-verify with that file (no re-accept
  needed). A later re-pairing generates a fresh host identity
  and the user repeats the Settings flow. Closing this needs an
  upstream FFI addition (accept-with-existing-identity).
- **G-2 — no setter for the RSD handshake UUID.** The library
  has `RsdHandshake::new_with_uuid` and a process-wide
  `set_default_handshake_uuid`, but the FFI exposes neither:
  every FFI tunnel uses `RsdHandshake::new`, i.e. the library
  default UUID (process-wide `OnceLock`, UUIDv3 of the device
  hostname when available, else random v4 — stable within one
  app launch, and stable across launches as long as the device
  name does not change). `DVTPairingStore` persists an RSD
  handshake UUID anyway (read back via `rsd_get_uuid` after
  each tunnel) so a future FFI addition can inject it; full
  iOS 27.2+ single-UUID compliance needs that upstream addition.
- **U-A — mdns-sd inside the iOS sandbox.** `pairable_host_accept`
  advertises `_remotepairing-pairable-host._tcp` itself via the
  Rust `mdns-sd` crate (raw multicast UDP). Whether that works
  inside the iOS app sandbox without the multicast entitlement
  is UNVERIFIED (no device, no entitlement in the app). If it
  is blocked, the broadcast must move to `NetService` and the
  accept must be split (bind without advertise) — an upstream
  change. The Swift side isolates this behind `DVTPairableHost`
  so the swap is local.
- **U-B — DVT on iOS 27.0.1.** No upstream evidence covers
  iOS 27.0.1 / iPhone Air; GeoPort Desktop has a public iOS 27
  report of "success reported, map does not move" (issue #195).
  The engine never claims map movement; see
  `Core/DVTSessionConfirmation.swift`.
