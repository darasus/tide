#!/usr/bin/env bash
# Regenerate assets/icon.png and assets/Tide.icns from scripts/icon.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

swift scripts/icon.swift assets/icon.png >/dev/null
SET="$(mktemp -d)/Tide.iconset"
mkdir -p "$SET"
for S in 16 32 128 256 512; do
  sips -z "$S" "$S" assets/icon.png --out "$SET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S * 2)) $((S * 2)) assets/icon.png --out "$SET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o assets/Tide.icns
echo assets/Tide.icns
