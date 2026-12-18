#!/bin/sh
# Renders the app icon and the header mark. Both come from web/icon.svg (drop + T), so the
# app, the site and the favicon match: icon.svg here is its full-bleed copy (iOS rounds the
# corners itself), mark.svg the rounded tile. Needs rsvg-convert (brew install librsvg).
set -e
cd "$(dirname "$0")"
A=../Raincity/Assets.xcassets
mkdir -p "$A/AppIcon.appiconset" "$A/Mark.imageset"
rm -f "$A"/Mark.imageset/*.png
rsvg-convert -w 1024 -h 1024 -b '#0A7C86' icon.svg -o "$A/AppIcon.appiconset/icon-1024.png"
for s in 1 2 3; do rsvg-convert -w $((26 * s)) -h $((26 * s)) mark.svg -o "$A/Mark.imageset/mark@${s}x.png"; done
cat > "$A/AppIcon.appiconset/Contents.json" <<'J'
{"images":[{"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
J
cat > "$A/Mark.imageset/Contents.json" <<'J'
{"images":[{"filename":"mark@1x.png","idiom":"universal","scale":"1x"},{"filename":"mark@2x.png","idiom":"universal","scale":"2x"},{"filename":"mark@3x.png","idiom":"universal","scale":"3x"}],"info":{"author":"xcode","version":1}}
J
