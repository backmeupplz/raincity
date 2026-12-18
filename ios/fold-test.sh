#!/bin/sh
# usage: SIM=<iPhone Duo udid> DUO=<checkout of github.com/tosbaha/duo-fold-control> ios/fold-test.sh
# Folds and unfolds the Duo simulator while RaincityUITests/Fold runs (open stop, search text, map position).
# duo-hinge sends Device Hub's hinge event through private CoreSimulator SPI, so it stays out of this repo.
set -e
cd "$(dirname "$0")"
: "${SIM:?set SIM to an iPhone Duo simulator udid}" "${DUO:?set DUO to a duo-fold-control checkout}"
[ -x "$DUO/tools/duo-hinge" ] || clang -fobjc-arc -framework Foundation -o "$DUO/tools/duo-hinge" "$DUO/tools/duo-hinge.m"
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl location "$SIM" set 49.2827,-123.1207
xcrun simctl privacy "$SIM" grant location com.borodutch.raincity 2>/dev/null || true
"$DUO/tools/duo-hinge" -d "$SIM" closed # the test runner won't launch on an unfolded Duo
python3 "$DUO/tools/duo-hinge-server.py" --port 8765 > /dev/null 2>&1 &
server=$!
trap 'kill $server' EXIT
sleep 1
# The exit status is the test's; a skipped test (no bridge, not a folded Duo) says so in the output.
xcodebuild -quiet -project Raincity.xcodeproj -scheme Raincity -destination "id=$SIM" -derivedDataPath build \
  test -only-testing:RaincityUITests/Fold
