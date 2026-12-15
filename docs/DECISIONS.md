# Decisions

1. **The name is Wayfare, not Drift.** The user asked for it. The bundle ID is `com.example.wayfare` and the URL scheme is `wayfare`.
2. **CI runs on the session branch.** The workflow triggers on every branch and on `v*` tags, because this session may only push to `claude/loving-pascal-xc479h`.
3. **idevice comes from StikDebug's vendored `libidevice_ffi.a`.** idevice has no release with an iOS library, and building it from source in CI would cost 10+ minutes. The pinned StikDebug commit is the one StikDebug ships, and it is checked by SHA-256. It contains only an arm64 device slice, so the Simulator build uses the mock backend.
4. **em_proxy comes from the v0.9.3 release XCFramework**, linked as a static library through module maps. It isn't an SPM binaryTarget, so both libraries are handled the same way.
5. **WireGuard keys are em_proxy's built-in keys**, which also means SideStore's config. They only protect a tunnel that never leaves the phone. Per-install keys need a patched em_proxy (ROADMAP).
6. **The real code differs from the brief:**
   - StikDebug's current code connects only over RPPairing. It finds the RemotePairing port with Bonjour, falls back to 49152, and uses lockdown port 62078 only through CoreDeviceProxy. Wayfare supports both: RPPairing as StikDebug does, and lockdown pairing through `idevice_tcp_provider_new` + CoreDeviceProxy for iOS 17.4–26.3.
   - On iOS 26.4+ the DDI is a cryptex (`cryptexd_install_ddi`), not a personalized image. Wayfare follows StikDebug and picks the method from the iOS version.
   - `location_simulation_new` borrows the remote server, so Wayfare keeps the server alive until the location handle is freed.
   - Wayfare uses no heartbeat client. StikDebug keeps location alive by re-sending every 4 s, and Wayfare does the same; a blocking `heartbeat_get_marco` loop would also block the serialized FFI actor.
7. **"Get from SideStore"** opens `sidestore://pairing?urlname=wayfare` and expects `wayfare://pairingFile?data=<base64>` back, as the brief describes. I didn't verify this against SideStore's source in this session. The import asks for confirmation and accepts standard and URL-safe base64.
8. **Loop on an open route** goes there and back along the same path, because teleporting back to the start would break the "no jumps" rule. A route whose ends are under 30 m apart is closed and repeats as a circuit.
9. **Natural stops for walking** are spaced about 700 m apart on average (random 0.5–1.5×), plus a 10 % chance at maneuvers.
10. **Cycling directions use walking geometry.** I couldn't confirm that MapKit offers cycling in iOS 26 without the SDK, so Walk, Run and Cycle use `.walking` and Drive uses `.automobile`.
11. **Deprecated MapKit/CoreLocation API.** `MKPlacemark` and `CLGeocoder` are deprecated in iOS 26 but still exist. They're used because their signatures are known; moving to `MKMapItem(location:address:)` and `MKReverseGeocodingRequest` is on the ROADMAP.
12. **Developer Mode is inferred, not queried.** No public API reports it, so onboarding marks it done once the device tunnel connects.
13. **The pairing file lives in Application Support**, excluded from backup and protected with `completeUntilFirstUserAuthentication`, so background reconnects can read it.
