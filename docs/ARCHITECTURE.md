# Wayfare architecture

Wayfare sets the iPhone's system-wide location through Apple's DVT LocationSimulation service (the one Xcode and StikDebug use). It reaches that service on the device itself through a WireGuard loopback tunnel. The tunnel is served by em_proxy running inside the Wayfare process.

## Binaries

| Library | Source | Pinned | SHA-256 |
|---|---|---|---|
| `libidevice_ffi.a` + `idevice.h` (MIT) | StikDebug repo, `StikDebug/idevice/` | commit `1a3b13dc7cd593b22dd38f0bdd12447737185e5c` | `.a` `4db23fe1…ecc8`, `.h` `69628679…a7ab4` |
| `EMProxy.xcframework` (AGPL-3.0) | em_proxy GitHub release | tag `v0.9.3` (commit `6e117e1`) | zip `3998789c…6c3` |

`scripts/fetch-deps.sh` downloads them, checks the SHA-256 of each, and lays them out as Clang modules in `Frameworks/idevice` and `Frameworks/EMProxy`. Only the `ios-arm64` (device) slices are linked, through `OTHER_LDFLAGS[sdk=iphoneos*]`. Simulator builds don't link them: the FFI code sits behind `#if !targetEnvironment(simulator)` and the app uses `MockLocationBackend` there.

## Ports and addresses

| What | Value |
|---|---|
| em_proxy UDP bind | `127.0.0.1:51820` |
| WireGuard interface | `10.7.0.10/24` |
| Device address in tunnel | `10.7.0.1` (only `10.7.0.1/32` is routed) |
| RemotePairing port | Bonjour `_remotepairing._tcp` (loopback result preferred), fallback `49152`, manual override in Settings |
| Lockdown port | `62078` |

## WireGuard config

It is identical to SideStore's `SideStore.conf`, with the tunnel named after the shared file `Wayfare.conf`:

```
[Interface]
PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
Address = 10.7.0.10/24

[Peer]
PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
AllowedIPs = 10.7.0.1/32
Endpoint = 127.0.0.1:51820
PersistentKeepalive = 25
```

These keys are compiled into em_proxy (`keys/server_privatekey`, `keys/client_publickey`). The config has no DNS line. Per-install keys are in ROADMAP.md.

## FFI functions used

em_proxy: `set_log_callback`, `start_emotional_damage("127.0.0.1:51820")` (`-4` = bind failed / port busy), `stop_emotional_damage`.

idevice:
- Pairing: `rp_pairing_file_from_bytes`, `rp_pairing_file_to_bytes`, `rp_pairing_file_free`, `idevice_pairing_file_from_bytes`
- RPPairing tunnel: `tunnel_create_rppairing(addr, len, "Wayfare", rp, NULL, NULL, &adapter, &handshake)` (borrows the pairing file and may refresh it, so Wayfare re-saves it)
- Lockdown tunnel: `idevice_tcp_provider_new` (consumes pairing) → `core_device_proxy_connect` → `core_device_proxy_get_server_rsd_port` → `core_device_proxy_create_tcp_adapter` (consumes proxy) → `adapter_connect(rsd_port)` → `rsd_handshake_new` (consumes stream)
- DDI: `image_mounter_connect_rsd`, `image_mounter_copy_devices`, `lockdownd_connect_rsd` + `lockdownd_get_value("UniqueChipID")`, `image_mounter_mount_personalized_rsd`; on iOS 26.4+: `cryptexd_installed_ddi`, `cryptex1_assets_load`, `cryptexd_install_ddi`
- Location: `remote_server_connect_rsd` → `location_simulation_new` (borrows the server, so both are kept alive together) → `location_simulation_set(lat, lon)` / `location_simulation_clear`
- Cleanup: `location_simulation_free`, `remote_server_free`, `rsd_handshake_free`, `adapter_free`, `idevice_provider_free`, `idevice_error_free`, `idevice_data_free`, `plist_free`

All calls run on the `IDeviceBridge` actor. Its executor is a private `DispatchSerialQueue`, so FFI calls never run on the main actor and never run concurrently.

## Connection sequence

1. **Proxy**: start em_proxy at launch.
2. **Tunnel**: if no `utun` interface carries `10.7.0.10`, report "WireGuard off". Otherwise open a TCP listener, connect to `10.7.0.1:<listener port>`, and check that a nonce comes back (the same idea as StikDebug's loopback test). If it doesn't, report "not looping".
3. **Pairing**: the file type is detected by content. A plist with `public_key`/`private_key`/`identifier` is RPPairing. One with `HostID` + `DeviceCertificate`/`HostPrivateKey` is lockdown.
4. **Device**: RPPairing goes through `tunnel_create_rppairing`. Lockdown goes through CoreDeviceProxy (see above). iOS 26.4 and later reject lockdown over the loopback, so RPPairing is needed there.
5. **DDI**: if the image isn't mounted, download it from `github.com/doronz88/DeveloperDiskImage` (StikDebug's source): `PersonalizedImages/Xcode_iOS_DDI_Personalized` before 26.4, `Xcode_iOS_DDI_Cryptex` from 26.4. Cache it in Application Support/DDI and mount it.
6. **Location**: open the DVT LocationSimulation channel.

While simulating, the last coordinate is re-sent every 4 s if nothing else was sent; that keeps the channel alive. A failed send marks the connection lost and reconnects with exponential backoff (0.5 s doubling to 15 s), then re-sends the last coordinate.

## Motion

`WayfareCore` is pure Foundation and is tested on CI with `swift test`:
- `RouteDensifier` resamples the route to 2–5 m points, with cumulative distance, a window-smoothed bearing, and the circumradius over ±8 m.
- `MotionSimulator` is deterministic given its seed. Cruise speed varies through an OU process (±8 % walking, ±12 % driving). Acceleration and braking are limited per mode. Curve caps follow `v = sqrt(a_lat · r)`, with a backward pass so the vehicle brakes ahead of curves. Natural stops are seeded. The lateral offset is rate-limited to 10 % of speed. The trip ends exactly at the destination. Match-ETA bisects the cruise speed against an offline run.
- `SimulationEngine` (actor) ticks at 1 Hz on `ContinuousClock`. A tick never advances more than 1.5 s, and the engine publishes an `AsyncStream<TripState>`.
- `IdleDrift` is a correlated 1–4 m wander while holding or paused.
- `CoordinateParser` handles decimal, hemispheres, DMS/DM, `geo:`, Apple Maps links and Google Maps links. `GPX` parses and exports.
