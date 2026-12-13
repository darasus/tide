#!/usr/bin/env bash
# Build Tide and wrap it in a macOS .app bundle.
#
#   ./scripts/bundle.sh                         release, host arch   → target/release/Tide.app
#   ./scripts/bundle.sh debug                   debug, host arch     → target/debug/Tide.app
#   ./scripts/bundle.sh release x86_64-apple-darwin                 → target/x86_64-apple-darwin/release/Tide.app
#
# The bundle is signed ad hoc so Apple silicon doesn't report it as damaged. CI re-signs it
# with a Developer ID when the signing secrets are configured (see release.yml).
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${1:-release}"
TARGET="${2:-}"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n 1)"

ARGS=()
[[ "$PROFILE" == "release" ]] && ARGS+=(--release)
[[ -n "$TARGET" ]] && ARGS+=(--target "$TARGET")
cargo build --locked ${ARGS[@]+"${ARGS[@]}"}

OUT="target/${TARGET:+$TARGET/}$PROFILE"
APP="$OUT/Tide.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/tide" "$APP/Contents/MacOS/Tide"
cp assets/Tide.icns "$APP/Contents/Resources/Tide.icns"
cp Privacy.txt "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/Tide-License.txt"
cp "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html" "$APP/Contents/Resources/"
python3 scripts/notices.py > "$APP/Contents/Resources/Third-Party-Notices.txt"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Tide</string>
  <key>CFBundleDisplayName</key><string>Tide</string>
  <key>CFBundleIdentifier</key><string>dev.tide.app</string>
  <key>CFBundleExecutable</key><string>Tide</string>
  <key>CFBundleIconFile</key><string>Tide</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>BitTorrent file</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSItemContentTypes</key><array><string>org.bittorrent.torrent</string></array>
      <key>CFBundleTypeExtensions</key><array><string>torrent</string></array>
    </dict>
  </array>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>Magnet link</string>
      <key>CFBundleURLSchemes</key><array><string>magnet</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null
echo "$APP"
