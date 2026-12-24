#!/usr/bin/env bash
# Store Apple credentials for the Tide CodeBuild project, after checking them.
#
#   ./scripts/setup-signing.sh path/to/DeveloperID.p12
#
# The .p12 is your "Developer ID Application" certificate with its private key: in Keychain
# Access, open "My Certificates", right-click it, choose Export, and set a password.
# The app-specific password comes from https://account.apple.com → Sign-In and Security.
# Secrets are read with hidden prompts and sent straight to Secrets Manager; nothing is
# written to disk except a temporary keychain that is deleted on exit.
set -euo pipefail

P12="${1:?usage: $0 path/to/DeveloperID.p12}"
[ -f "$P12" ] || { echo "No such file: $P12" >&2; exit 1; }
: "${AWS_REGION:?Set AWS_REGION to the CodeBuild region}"
: "${SIGNING_SECRET:?Set SIGNING_SECRET to the name for a new AWS secret}"

# Import into a throwaway keychain, as CI does, and find the Developer ID identity in it.
TMP="$(mktemp -d)"
KEYCHAIN="$TMP/check.keychain-db"
trap 'security delete-keychain "$KEYCHAIN" 2>/dev/null || true; rm -rf "$TMP"' EXIT
security create-keychain -p check "$KEYCHAIN"
for TRY in 1 2 3; do
  # The password set in Keychain Access's export dialog, not the Mac login password.
  read -rsp "Password set when exporting $(basename "$P12") (blank if none): " P12_PASSWORD; echo
  if security import "$P12" -k "$KEYCHAIN" -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null 2>&1; then
    break
  fi
  echo "That password doesn't open $(basename "$P12")." >&2
  [ "$TRY" = 3 ] && { echo "Giving up. Export the certificate again with a new password and rerun." >&2; exit 1; }
done
IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" \
  | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -n 1)"
[ -n "$IDENTITY" ] || { echo "No valid Developer ID Application identity with a private key in $P12" >&2; exit 1; }
TEAM_ID="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$IDENTITY")"
echo "Certificate: $IDENTITY"

read -rp "Apple ID email: " APPLE_ID
read -rsp "App-specific password: " APPLE_APP_SPECIFIC_PASSWORD; echo

echo "Checking the notarization credentials with Apple..."
xcrun notarytool history --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" \
  --team-id "$TEAM_ID" >/dev/null \
  || { echo "Apple rejected the Apple ID / app-specific password for team $TEAM_ID" >&2; exit 1; }

[[ "$TEAM_ID" == F7V5WN6QMV ]] || { echo "Wrong signing team for Tide." >&2; exit 1; }
export APPLE_ID APPLE_APP_SPECIFIC_PASSWORD TEAM_ID P12_PASSWORD SIGNING_SECRET AWS_REGION
python3 - "$P12" <<'PY'
import base64, json, os, sys
from pathlib import Path
import boto3
values = dict(MAC_CSC_LINK=base64.b64encode(Path(sys.argv[1]).read_bytes()).decode(),
              MAC_CSC_KEY_PASSWORD=os.environ["P12_PASSWORD"], APPLE_TEAM_ID=os.environ["TEAM_ID"],
              APPLE_ID=os.environ["APPLE_ID"], APPLE_APP_SPECIFIC_PASSWORD=os.environ["APPLE_APP_SPECIFIC_PASSWORD"])
secret = boto3.client("secretsmanager", region_name=os.environ["AWS_REGION"]).create_secret(
    Name=os.environ["SIGNING_SECRET"], SecretString=json.dumps(values))
print("SigningSecretArn", secret["ARN"])
PY
