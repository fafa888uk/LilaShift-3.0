<!-- SPDX-License-Identifier: GPL-3.0-only -->
# NOTICE — DVT developer-simulation engine (idevice FFI)

The DVT virtual-location engine in this directory
(`GestaltX/DVTPort/`) talks to Apple's Developer Tools
(`com.apple.instruments.dtservicehub` / `LocationSimulation`)
through the open-source **idevice** library. It is the only
virtual-location route in LilaShift: the Reloc MFi route
(`GestaltX/RelocPort/`) retired in 5.1.2 stage 2. The two
routes shared no session object and no credentials while
both existed.

- Upstream: https://github.com/jkcoxson/idevice
- Upstream version used: **idevice-ffi v0.1.68**
- Upstream commit pinned: **`c8fff6d7fb2690eaeb591ce510754effa7b1e19b`**
  ("fix(ffi): use new adapter stream ownership API")
- Upstream license: **MIT** (`Copyright 2026 Jackson Coxson`).
  The full text is bundled with this app as
  `GestaltX/Licenses/idevice-MIT.txt` — **to be added by the
  validator** (this implementer does not touch
  `THIRD_PARTY_NOTICES.md` / `GestaltX/Licenses/`; see the
  handoff note in `records/dvt-impl1-engine.md`).
- Upstream features built: `remote_pairing` + `rsd` + `xpc` +
  `dvt` + `location_simulation` + `core_device_proxy` +
  `tunnel_tcp_stack` + `tcp` + `ring` (plus `obfuscate`).
  `aws-lc` is deliberately NOT used (iOS build problem noted
  in the audit).

## What was taken

- **Nothing was copied from upstream source.** The Rust code
  is not vendored: `FFI/build-xcframework.sh` clones the
  pinned commit at build time, builds the upstream `ffi`
  crate, and assembles `IDevice.xcframework`. The only
  upstream-derived artifact checked in is `FFI/IDeviceFFI.h`,
  a hand-written, reviewed subset of the cbindgen-generated
  header (DVT path only), verified declaration-by-declaration
  against the pinned `ffi/src/*.rs`.
- `FFI/patches/idevice-fix14-preset-code.patch` (fix14, 5.1.1)
  is a hand-authored patch file, not vendored upstream source:
  it is applied by `build-xcframework.sh` to the freshly
  cloned pin at build time and adds one field plus one FFI
  function (`pairable_host_set_setup_code`) so the app can
  preset the 6-digit pairing code. See `FFI/README.md`
  ("Local patches") for the upstream status and the
  correction to the earlier `6fb49ae` claim.
- `Core/*.swift` is LilaShift's own new work, written from the
  protocol description in the DVT audit
  (`records/dvt-port-audit-2026-11-30.md` §2–§5) and from the
  verified FFI signatures. It is marked GPL-3.0-only per the
  repository convention for new files.

## What was NOT taken

- **GeoPort Desktop** (`GeoPortApp/geoport-desktop`, GPL-3.0):
  only its *flow order* (discover → developer-mode gate →
  tunnel probe → DVT set → hold session → clear) was borrowed.
  Its DVT calls are stale against current pymobiledevice3
  (`DvtSecureSocketProxyService` has zero hits at HEAD; the
  current entry is `DvtProvider` + async `LocationSimulation`)
  and were not copied.
- **pymobiledevice3** (`doronz88/pymobiledevice3`, GPL-3.0):
  protocol logic only (RSD handshake, DTX capability
  handshake, `simulateLocationWithLatitude:longitude:` /
  `stopLocationSimulation`), re-expressed in Swift/Rust-FFI
  terms. No pymobiledevice3 code was copied.
- **GeoPort iOS / RoamControl**: closed-source / no public
  source. Nothing copied; only public documentation claims
  were used as flow references.
- **Locus** (`ChrisMack32/Locus`, MIT) and **LocSim**
  (`oscs1024-pixel/locsim`, MIT): architecture references
  only (idevice FFI + LocalDevVPN loopback + Keychain
  storage). No code copied.

## Honesty notes (carried into the UI by implementer two)

- A successful DVT `set` is **not** proof that the map moved.
  The engine reports a separate session-level confirmation
  (own `CLLocationManager` read-back, `isSimulatedBySoftware`)
  and the UI must show "unconfirmed" until that passes; only
  the user seeing the blue dot move in Apple Maps counts as
  real confirmation.
- DVT simulation is developer simulation
  (`isSimulatedBySoftware = true`). Apps with their own
  location checks (Pokémon GO, DingTalk enhanced checks) reject
  it; that is expected behaviour with no workaround, and the UI
  must say so.
- No shared MFi credential is bundled. DVT needs no MFi
  credential at all; it needs Developer Mode + pairing +
  LocalDevVPN (external app).
- iOS 27.0.1 / iPhone Air effectiveness is **unverified**:
  no upstream evidence covers that combination, and GeoPort
  Desktop has a public iOS 27 report of "success reported,
  map does not move" (issue #195). Real-device acceptance by
  the user is the only proof.

## UI side (implementer two, DVT page)

- The DVT destination page (`GestaltX/DVTPort/UI/`) is
  LilaShift's own new work (GPL-3.0-only). It reuses only
  transport-free pieces from the former Reloc port, now in
  `GestaltX/LocationShared/`: `GPXCodec` (GPX parse / waypoint
  export), `NominatimSearchClient` (place search) and
  `FavoriteLocation` + the favorites store. The Reloc page
  itself is deleted (5.1.2 stage 2): `MapPickerView` /
  `PlacesSheet` / `FavoriteEditorSheet` were bound to
  `RelocViewModel` and are gone with it; the DVT page has its
  own map, search and favorites sheets. `FreehandDrawingOverlay`
  was closure-based and directly reusable, but had no DVT
  consumer in v1 (fixed pin only, no route playback), so it
  was deleted, not wired in.
  `TrajectoryEngine` / `JoystickDriver` (NMEA tick loop),
  `LiveCoreLocationMonitor` (`nudgeForAccessoryLock` /
  `pulseForAccessoryLock`), `BackgroundKeepAlive` (MFi
  `locationd` nudge) and `LocationRefreshPresenter` (Reloc PiP
  guide) were checked line by line and **not** reused: their
  steppers and nudges carry MFi / NMEA / accessory-lock
  semantics that are meaningless or wrong under DVT, and they
  are deleted with the Reloc route. No Reloc MFi code
  (`IAP2Link`, `AccessoryLocationSession`,
  `NMEAGenerator`, MFi credential store, ObjC files) is
  referenced by the DVT page — none of it remains in the tree.
- **LocalDevVPN** (`jkcoxson/LocalDevVPN`, StosVPN License,
  Copyright (c) 2025 SideStore Team,
  https://apps.apple.com/us/app/localdevvpn/id6755608044):
  not bundled, no code reused. The DVT page only opens the
  external app with `localdevvpn://enable?scheme=gestaltx`
  and, after the user returns, probes the loopback itself
  (utun `10.7.x.x` interface + TCP `10.7.0.1:49152`) before
  enabling location. The launch-prompt switch only controls
  whether the page prompts the user to connect; it never
  fires the URL scheme or an App Intent by itself.
- Pairing identity is stored in the device-only Keychain
  (see `Core/DVTPairingStore.swift`), never in files. The
  6-digit code is shown once per attempt, never logged or
  persisted. Every re-pairing generates a fresh host identity
  (gap G-1): the user repeats the full Settings flow.
