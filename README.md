# wayfare

wayfare sets your iPhone's location system-wide, from the iPhone itself, using Apple's developer location-simulation service, the same one Xcode uses. You need only two apps: **wayfare** (sideloaded with a free Apple ID) and the official **WireGuard** app from the App Store.

You can teleport anywhere, or take realistic simulated walks, runs, rides and drives along Apple Maps routes. The motion includes natural speed changes, braking for curves and short stops.

> wayfare runs a tiny WireGuard server ([em_proxy](https://github.com/SideStore/em_proxy)) inside the app. The WireGuard app connects to it, and the traffic loops back to the iPhone's own developer services ([idevice](https://github.com/jkcoxson/idevice)). Only `10.7.0.1` goes through the tunnel; your normal internet traffic is untouched.

## Requirements
- iOS 26.0 or later on a real iPhone. iOS 17.4–25 is not a target of this build.
- Developer Mode on.
- Wi-Fi recommended (the loopback is known to fail on mobile data with some setups).

## Setup
1. **Sideload wayfare.** Download `wayfare.ipa` (see below) and install it with SideStore, iloader, SideInstaller or similar.
2. **Turn on Developer Mode.** Go to Settings › Privacy & Security › Developer Mode, turn it on and restart.
3. **Install WireGuard** from the App Store.
4. **Add the tunnel.** In wayfare tap **Add to WireGuard** (on the main sheet or in the connection pill), pick WireGuard in the share sheet, and allow the VPN configuration. If WireGuard isn't offered, tap **Save as file** and import it in WireGuard with + › Create from file or archive.
5. **Turn the tunnel on** in WireGuard or in Settings › VPN.
6. **Get a pairing file:**
   | iOS | What you need |
   |---|---|
   | 26.4 and later | Remote pairing (RPPairing) file, from [idevice_pair](https://github.com/jkcoxson/idevice_pair) / iloader (computer, once), or from SideStore |
   | 26.0–26.3 | Lockdown pairing file (`.mobiledevicepairing`) from idevice_pair, iloader or SideStore |
   | 27 | On-device pairing is on the roadmap; use one of the above for now |

   If you installed wayfare with SideStore, tap **Get from SideStore**. Otherwise tap **Import pairing file**.
7. **Finish setup.** wayfare downloads and mounts the Developer Disk Image. Then run **Test teleport** in the setup checklist.

## Using it
- **Teleport:** touch and hold the map, then tap **Teleport**. You can also search for a place, or paste coordinates or an Apple Maps or Google Maps link. Short links from the Share button work too; wayfare asks Google or Apple where they lead.
- **Trips:** tap **Start trip** on a place. Pick Walk, Run, Cycle, Drive or Custom, a speed, a speed style (Steady, Natural or Match Apple Maps ETA) and a route. Touch and hold the map to add up to 5 stops.
- **Stop** (red, top-left) always returns the iPhone to its real location.
- Keep wayfare running. If iOS ends it, the tunnel and the simulation end too. wayfare uses background location while simulating; turn on *Extra keep-alive* in Settings for more resilience.

## Troubleshooting
| Symptom | What to do |
|---|---|
| **Add to WireGuard shows no WireGuard option** | Tap **Save as file**, then in WireGuard tap + › Create from file or archive and pick `wayfare.conf`. |
| **"WireGuard is reconnecting" for 10–15 s after reopening wayfare** | This is expected. The tunnel server lives inside wayfare, so a restarted wayfare is a new server. WireGuard only starts a new handshake after about 15 s without replies. Turning the tunnel off and on in WireGuard skips the wait. |
| **WireGuard off** | Open WireGuard and turn on the *wayfare* tunnel. Only one VPN can be active at a time. |
| **Tunnel on but nothing answers** | Re-add the tunnel from wayfare (another app's config may be active), then tap Retry. |
| **Port 51820 in use** | Another app (SideStore, StikDebug…) is running its own em_proxy. Close it from the app switcher and retry. |
| **Pairing rejected** | Changing your passcode or resetting invalidates pairing files. Make a new one. On iOS 26.4+ it must be an RPPairing file. |
| **DDI mount failed** | Check that Developer Mode is on, the iPhone is unlocked and you're on a working network, then retry. *Delete downloaded disk images* in Settings forces a fresh download. |
| **Location indicator in the Dynamic Island** | Turn off *Show in Dynamic Island* in Settings. iOS only hides it if wayfare's location access is *Always*. |
| **Simulation stops in the background** | Allow location *Always*, turn on *Extra keep-alive*, and don't swipe wayfare away. |
| **Works on Wi-Fi, not on mobile data** | This is a known limit of the WireGuard loopback. Use Wi-Fi. |

The connection pill shows each stage. *Copy diagnostics* there includes recent logs.

## Download
- **Every push:** GitHub › Actions › *Build* › latest run › artifact **wayfare.ipa** (unsigned; your sideloading tool signs it).
- **Releases:** [GitHub Releases](https://github.com/nethrice/wayfare/releases) has `wayfare.ipa` for each version (`v*` tags).

## Build from source
wayfare builds on macOS with Xcode 26:
```sh
./scripts/fetch-deps.sh          # pinned, SHA-256-checked idevice + em_proxy
brew install xcodegen && xcodegen generate
swift test --package-path WayfareCore
open Wayfare.xcodeproj
```
The Simulator uses a mock backend (no device services there). Launch with `-demo` to see a sample teleport and drive. `scripts/make-icon.py` (Pillow) regenerates the app icon.

More detail is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/DECISIONS.md](docs/DECISIONS.md) and [ROADMAP.md](ROADMAP.md).

## License
AGPL-3.0 (em_proxy and StikDebug are AGPL). See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). If you distribute a modified wayfare, you must publish its source.
