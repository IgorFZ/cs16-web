#!/bin/bash
# Inject custom skin files (.mdl, .wav, .spr) from ./custom-skins/models/ into valve.zip
# so browser clients download and mount them alongside the server.
#
# Place your custom models under:
#   ./custom-skins/models/<subdir>/<file>.mdl
# Example:
#   ./custom-skins/models/ak47_redline/v_ak47.mdl
# Which maps to `models/custom/ak47_redline/v_ak47.mdl` on both server and client.
set -e
cd "$(dirname "$0")"

if [ ! -f valve.zip ]; then
  echo "valve.zip missing — run ./start.sh first."
  exit 1
fi

mkdir -p custom-skins/models

FILES=$(find custom-skins/models -type f \( -iname '*.mdl' -o -iname '*.wav' -o -iname '*.spr' \) 2>/dev/null || true)
if [ -z "$FILES" ]; then
  echo "No custom skin files found in ./custom-skins/models (skipping)."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/cstrike/models/custom"
cp -R custom-skins/models/. "$TMP/cstrike/models/custom/"

(
  cd "$TMP"
  zip -1 -rq "$OLDPWD/valve.zip" cstrike/models/custom
)

echo "✓ Custom skins injected into valve.zip (cstrike/models/custom/)"
