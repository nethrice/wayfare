#!/usr/bin/env bash
# Downloads the prebuilt native libraries Wayfare links against, pinned by
# commit/tag and verified by SHA-256. Output: Frameworks/{idevice,EMProxy}.
set -euo pipefail
cd "$(dirname "$0")/.."

STIKDEBUG_COMMIT="1a3b13dc7cd593b22dd38f0bdd12447737185e5c"
IDEVICE_BASE="https://raw.githubusercontent.com/StephenDev0/StikDebug/${STIKDEBUG_COMMIT}/StikDebug/idevice"
IDEVICE_H_SHA="696286794e8cf1c18a91d4dab5046cef4d9bae352f5e7a1ad33fbc0ba30d7ab4"
IDEVICE_A_SHA="4db23fe1d342927b9480bb9a8577f219994365621dc28aa0018e23ea1990ecc8"

EMPROXY_TAG="v0.9.3"
EMPROXY_URL="https://github.com/SideStore/em_proxy/releases/download/${EMPROXY_TAG}/EMProxy.xcframework.zip"
EMPROXY_SHA="3998789c38d09b55e488d46e31897affc7bbcb9c244d7a9d5b2d5cf6afd916c3"

sha() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

fetch() { # url dest sha
  local url="$1" dest="$2" want="$3"
  if [[ -f "$dest" && "$(sha "$dest")" == "$want" ]]; then echo "cached: $dest"; return; fi
  echo "fetching: $url"
  curl -fsSL --retry 4 --retry-delay 3 -o "$dest.tmp" "$url"
  local got; got="$(sha "$dest.tmp")"
  if [[ "$got" != "$want" ]]; then echo "SHA-256 mismatch for $url: got $got want $want" >&2; rm -f "$dest.tmp"; exit 1; fi
  mv "$dest.tmp" "$dest"
}

mkdir -p Frameworks/idevice Frameworks/EMProxy Frameworks/.downloads
fetch "$IDEVICE_BASE/idevice.h" Frameworks/idevice/idevice.h "$IDEVICE_H_SHA"
fetch "$IDEVICE_BASE/libidevice_ffi.a" Frameworks/idevice/libidevice_ffi.a "$IDEVICE_A_SHA"
cat > Frameworks/idevice/module.modulemap <<'MAP'
module idevice [system] {
  header "idevice.h"
  export *
}
MAP

fetch "$EMPROXY_URL" Frameworks/.downloads/EMProxy.xcframework.zip "$EMPROXY_SHA"
rm -rf Frameworks/.downloads/EMProxy.xcframework
(cd Frameworks/.downloads && unzip -q -o EMProxy.xcframework.zip)
SLICE=Frameworks/.downloads/EMProxy.xcframework/ios-arm64
cp "$SLICE/libem_proxy.a" Frameworks/EMProxy/libem_proxy.a
cp "$SLICE/Headers/EMProxy/em_proxy.h" Frameworks/EMProxy/em_proxy.h
cat > Frameworks/EMProxy/module.modulemap <<'MAP'
module EMProxy [system] {
  header "em_proxy.h"
  export *
}
MAP
echo "Dependencies ready:"; ls -la Frameworks/idevice Frameworks/EMProxy
