# Roadmap

Planned or deferred, with the reason.

## Should (deferred from v1 for time)
- **On-device pairing on iOS 27.** `tunnel_create_rppairing` can run pair-setup with a PIN callback; StikDebug's flow needs a Local Network prompt, a code shown on screen and as a notification, and a guide to Settings › Developer Mode › "Pair with wayfare". Until then, use SideStore or import a file.
- **Joystick mode** on the same motion pipeline: a virtual stick that feeds heading and speed into `MotionSimulator`.
- **GPX import and export in the UI.** The parser and exporter are already in WayfareCore and tested.
- **Repeat count**, and **drawing a custom route by tapping the map**. Long-press in planning mode already adds waypoints.
- **Simulator screenshots in CI**: the step exists and is non-blocking; check that it captures the right moments.

## Won't (for now)
- **Per-install WireGuard keys.** They need em_proxy patched to read keys at runtime.
- **Trip history.**
- **Tunnel port fallback** when 51820 is busy. The app shows an error instead.
- **Localization.**
- **Device and simulator slices of idevice built from source in CI**, which would allow the real backend in the Simulator.

## Tech debt
- Replace the deprecated `MKPlacemark`/`CLGeocoder` calls with the iOS 26 MapKit equivalents.
