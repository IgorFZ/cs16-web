#!/bin/bash
# Regenerate the patched in-browser client (web/main.js) from the pinned upstream image.
set -e
cd "$(dirname "$0")"

IMG=$(grep -E '^FROM yohimik/cs-web-server' Dockerfile.cs16 2>/dev/null | awk '{print $2}' | head -1)
if [ -z "$IMG" ]; then
  IMG=$(awk '/^  cs16-web:/{f=1} f && /^    image:/{print $2; exit}' docker-compose.yml)
fi
[ -n "$IMG" ] || { echo "Could not determine base cs-web-server image."; exit 1; }
echo "Extracting web client from $IMG ..."

CID=$(docker create --platform linux/386 "$IMG")
trap 'docker rm -f "$CID" >/dev/null 2>&1' EXIT
TMP=$(mktemp -d)
docker cp "$CID:/xashds/public/assets" "$TMP/assets" >/dev/null

MAINJS=$(cd "$TMP/assets" && ls main-*.js | head -1)
if [ -z "$MAINJS" ]; then echo "Could not find main-*.js in image"; exit 1; fi
echo "Bundle: $MAINJS"

mkdir -p web
perl -0pe 's/=new Xash3DWebRTC\(/=window.__xash=new Xash3DWebRTC(/' "$TMP/assets/$MAINJS" > web/main.js
if ! grep -q "window.__xash=new Xash3DWebRTC(" web/main.js; then
  echo "Patch did not apply — upstream bundle changed; inspect manually."; exit 1
fi

perl -i -pe "s#/assets/main-[A-Za-z0-9_-]+\.js#/assets/$MAINJS#g" web/index.html
perl -i -pe "s#/xashds/public/assets/main-[A-Za-z0-9_-]+\.js#/xashds/public/assets/$MAINJS#g" docker-compose.yml

echo "Done. web/main.js regenerated and references updated to $MAINJS"
