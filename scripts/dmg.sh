#!/usr/bin/env bash
# Package a built Tide.app into dist/Tide-<version>-<arch>.dmg (with an Applications link)
# and dist/Tide-<version>-<arch>.zip.
#
#   ./scripts/dmg.sh target/aarch64-apple-darwin/release/Tide.app arm64
set -euo pipefail
cd "$(dirname "$0")/.."

APP="$1"
ARCH="$2"
VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n 1)"
NAME="Tide-$VERSION-$ARCH"

mkdir -p dist
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Tide.app"
ln -s /Applications "$STAGE/Applications"

rm -f "dist/$NAME.dmg" "dist/$NAME.zip"
hdiutil create -volname "Tide" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/$NAME.dmg" >/dev/null
ditto -c -k --keepParent "$APP" "dist/$NAME.zip"
echo "dist/$NAME.dmg"
echo "dist/$NAME.zip"
