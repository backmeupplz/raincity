#!/bin/sh
# usage: SIM=<udid> ios/sim.sh <shot-name> [launch args...]
# Builds Debug (BUILD=0 skips), installs, launches with the args and saves screenshots/<shot-name>.png.
# AT=lat,lon moves the simulated rider. FRESH=1 reinstalls (no cached result). LOC=grant|revoke|reset sets location permission (default grant, at downtown Vancouver).
# ORIENT=landscape|portrait rotates the device first (via the Rotate UI test). THEME=light|dark, on an iPhone Duo DISPLAY_N=1 (cover) or 3 (inner) is required, WAIT seconds before the shot (default 4).
# Debug launch args: -api http://127.0.0.1:8080 (local backend), -stop <id>, -search <query>.
set -e
cd "$(dirname "$0")"
: "${SIM:?set SIM to a simulator udid}"
xcrun simctl boot "$SIM" 2>/dev/null || true
[ "${BUILD:-1}" = 0 ] || xcodebuild -quiet -project Raincity.xcodeproj -scheme Raincity -destination "id=$SIM" -derivedDataPath build build 2>&1 | tail -20
N=$1; shift
if [ -n "$ORIENT" ]; then
  T=$(echo "$ORIENT" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')
  xcodebuild -quiet -project Raincity.xcodeproj -scheme Raincity -destination "id=$SIM" -derivedDataPath build \
    test -only-testing:"RaincityUITests/Rotate/test$T" 2>&1 | grep -E "error|failed" || true
fi
xcrun simctl terminate "$SIM" com.borodutch.raincity 2>/dev/null || true
[ -z "$FRESH" ] || xcrun simctl uninstall "$SIM" com.borodutch.raincity
xcrun simctl install "$SIM" build/Build/Products/Debug-iphonesimulator/Raincity.app
xcrun simctl ui "$SIM" appearance "${THEME:-light}"
xcrun simctl location "$SIM" set "${AT:-49.2827,-123.1207}"
case "${LOC:-grant}" in
  reset) xcrun simctl privacy "$SIM" reset location com.borodutch.raincity ;;
  *) xcrun simctl privacy "$SIM" "${LOC:-grant}" location com.borodutch.raincity ;;
esac
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
xcrun simctl launch "$SIM" com.borodutch.raincity "$@" >/dev/null
sleep "${WAIT:-4}"
mkdir -p screenshots
xcrun simctl io "$SIM" screenshot ${DISPLAY_N:+--display=$DISPLAY_N} "screenshots/$N.png" >/dev/null 2>&1
echo "screenshots/$N.png"
