#!/usr/bin/env bash
# GitHub Actions signs prebuilt bundles. The standalone CodeBuild path also builds and publishes.
set -euo pipefail
umask 077
: "${TIDE_STORE:?}"
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
if [[ $# == 0 ]]; then
    : "${SIGNING_SECRET:?}" "${RELEASE_BUCKET:?}"
    for target in aarch64-apple-darwin x86_64-apple-darwin; do
        ./scripts/bundle.sh release "$target"
    done
elif [[ $# != 1 || "$1" != --sign-only ]]; then
    echo "Usage: $0 [--sign-only]" >&2
    exit 2
else
    : "${MAC_CSC_LINK:?}" "${MAC_CSC_KEY_PASSWORD?}" "${APPLE_ID:?}" "${APPLE_APP_SPECIFIC_PASSWORD:?}" "${APPLE_TEAM_ID:?}"
fi

temp=$(mktemp -d)
keychain="$temp/signing.keychain-db"
trap 'security delete-keychain "$keychain" 2>/dev/null || true; rm -rf "$temp"' EXIT
python3 - "$temp" "$@" <<'PY'
import base64, json, os, sys
from pathlib import Path
if sys.argv[2:] == ["--sign-only"]:
    secret = os.environ
else:
    import boto3
    secret = json.loads(boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["SIGNING_SECRET"])["SecretString"])
folder = Path(sys.argv[1])
(folder / "id.p12").write_bytes(base64.b64decode(secret["MAC_CSC_LINK"]))
for name in ("MAC_CSC_KEY_PASSWORD", "APPLE_ID", "APPLE_APP_SPECIFIC_PASSWORD", "APPLE_TEAM_ID"):
    (folder / name).write_text(secret[name])
PY
unset MAC_CSC_LINK MAC_CSC_KEY_PASSWORD APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID
team=$(cat "$temp/APPLE_TEAM_ID")
[[ "$team" == F7V5WN6QMV ]] || exit 1
password=$(openssl rand -base64 24)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$temp/id.p12" -k "$keychain" -P "$(cat "$temp/MAC_CSC_KEY_PASSWORD")" -T /usr/bin/codesign
rm -f "$temp/id.p12" "$temp/MAC_CSC_KEY_PASSWORD"
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" | grep "Developer ID Application: .*($team)" | awk 'NR==1 {print $2}')
[[ -n "$identity" ]] || exit 1
for arch in arm64 x64; do
    target=aarch64-apple-darwin
    cpu=arm64
    if [[ "$arch" == x64 ]]; then target=x86_64-apple-darwin; cpu=x86_64; fi
    app="target/$target/release/Tide.app"
    base="dist/Tide-$VERSION-$arch"
    [[ "$(plutil -extract TideStore raw "$app/Contents/Info.plist")" == "$TIDE_STORE" ]] || exit 1
    [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$VERSION" ]] || exit 1
    lipo "$app/Contents/MacOS/Tide" -verify_arch "$cpu"
    codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity" "$app"
    codesign --verify --deep --strict "$app"
    ./scripts/dmg.sh "$app" "$arch"
    codesign --force --timestamp --keychain "$keychain" --sign "$identity" "$base.dmg"
    xcrun notarytool submit "$base.dmg" --wait --apple-id "$(cat "$temp/APPLE_ID")" \
        --password "$(cat "$temp/APPLE_APP_SPECIFIC_PASSWORD")" --team-id "$team"
    for artifact in "$base.dmg" "$app"; do
        xcrun stapler staple "$artifact"
        xcrun stapler validate "$artifact"
    done
    rm -f "$base.zip"
    ditto -c -k --keepParent "$app" "$base.zip"
done
if [[ $# == 0 ]]; then
    python3 scripts/publish.py "$VERSION"
fi
