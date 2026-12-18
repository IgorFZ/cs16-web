#!/bin/bash
# Start the CS 1.6 VPS server (ARM64/x86_64 + Signed Auth + HTTPS + AMX Mod X Skins/XP).
set -e
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "✗ Missing .env file. Run: cp .env.example .env  and fill in CS16_DOMAIN and CS16_LAUNCH_SECRET."
  exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

if [ -z "${CS16_LAUNCH_SECRET:-}" ] || [ "$CS16_LAUNCH_SECRET" = "troque-por-um-segredo-forte" ]; then
  echo "✗ Please set a strong CS16_LAUNCH_SECRET in .env (must match your main website)."
  exit 1
fi

if [ -z "${CS16_DOMAIN:-}" ]; then
  echo "✗ Please set CS16_DOMAIN in .env (e.g. cs.example.com)."
  exit 1
fi

detect_local_ip() {
  local addr
  addr=$(ipconfig getifaddr en0 2>/dev/null) || addr=$(ipconfig getifaddr en1 2>/dev/null) || true
  if [ -z "$addr" ] && command -v ip >/dev/null 2>&1; then
    addr=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
  fi
  if [ -z "$addr" ] && command -v hostname >/dev/null 2>&1; then
    addr=$(hostname -I 2>/dev/null | awk '{print $1}')
  fi
  printf '%s' "$addr"
}

detect_public_ip() {
  if [ -n "${PUBLIC_IP:-}" ]; then
    printf '%s' "$PUBLIC_IP"
    return 0
  fi
  local addr=""
  if command -v curl >/dev/null 2>&1; then
    addr=$(curl -4 -fsS --max-time 4 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 4 https://ifconfig.me 2>/dev/null || true)
  fi
  if [ -z "$addr" ]; then
    addr=$(detect_local_ip)
  fi
  printf '%s' "$addr"
}

if ! docker info >/dev/null 2>&1; then
  echo "Docker isn't running. Start it ('sudo systemctl start docker'), then re-run ./start.sh"
  exit 1
fi

# On ARM64 hosts, ensure qemu-i386 binfmt_misc is registered for platform: linux/386
ARCH=$(uname -m)
if [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
  if ! ls /proc/sys/fs/binfmt_misc/*i386* >/dev/null 2>&1 && ! grep -q "qemu-i386" /proc/sys/fs/binfmt_misc/* 2>/dev/null; then
    echo "ARM64 detected without 386 emulation registered in binfmt_misc."
    echo "Install QEMU binfmt support first:"
    echo "  sudo apt-get update && sudo apt-get install -y qemu-user-static binfmt-support"
    echo "  # or: docker run --privileged --rm tonistiigi/binfmt --install 386"
    exit 1
  fi
fi

# Ensure bind-mounted directories exist with writable vault permissions for container user xashds
mkdir -p custom-skins/models data/vault
chmod 777 data/vault

# First run: build the patched in-browser client
if [ ! -f web/main.js ]; then
  echo "Preparing patched web client..."
  ./prepare-client.sh
  CHANGED=1
fi

# First run: extract valve.zip from pinned upstream image
[ -d valve.zip ] && rmdir valve.zip 2>/dev/null || true
if [ ! -f valve.zip ] || ! unzip -l valve.zip >/dev/null 2>&1; then
  [ -f valve.zip ] && { echo "valve.zip is present but not a valid zip — rebuilding."; rm -f valve.zip; }
  IMG=$(grep -E '^FROM yohimik/cs-web-server' Dockerfile.cs16 | awk '{print $2}' | head -1)
  [ -n "$IMG" ] || { echo "✗ could not read base image from Dockerfile.cs16."; exit 1; }
  echo "Building valve.zip from $IMG (one-time, ~400 MB)..."
  CID=$(docker create --platform linux/386 "$IMG") || { echo "✗ could not access server image — check your connection."; exit 1; }
  STAGE=$(mktemp -d)
  docker cp "$CID:/xashds/valve" "$STAGE/valve"
  docker cp "$CID:/xashds/cstrike" "$STAGE/cstrike"
  docker rm -f "$CID" >/dev/null 2>&1
  TARGET="$(pwd)/valve.zip"
  ( cd "$STAGE" && zip -1 -rq "$TARGET" valve cstrike \
      -x "*.so" -x "*.dll" -x "*.exe" -x "*.dylib" -x "valve/dlls/*" -x "*/logs/*" \
      -x "valve/maps/*" -x "valve/media/*" -x "valve/overviews/*" \
      -x "valve/sound/scientist/*" -x "valve/sound/barney/*" -x "valve/sound/hgrunt/*" \
      -x "valve/sound/holo/*" -x "valve/sound/gman/*" -x "valve/sound/nihilanth/*" \
      -x "valve/sound/garg/*" -x "valve/sound/gonarch/*" -x "valve/sound/agrunt/*" \
      -x "valve/sound/bullchicken/*" -x "valve/sound/ichy/*" -x "valve/sound/tentacle/*" \
      -x "valve/sound/aslave/*" -x "valve/sound/zombie/*" -x "valve/sound/houndeye/*" \
      -x "valve/sound/headcrab/*" -x "valve/sound/ambience/*" -x "valve/sound/tride/*" )
  rm -rf "$STAGE"
  unzip -l valve.zip >/dev/null 2>&1 || { echo "✗ valve.zip build failed."; exit 1; }
  CHANGED=1
fi

# Inject custom maps and custom skins into valve.zip
if [ -f valve.zip ] && ! unzip -l valve.zip "cstrike/maps/cs_mansion.bsp" >/dev/null 2>&1; then
  echo "Adding custom maps..."
  ./add-maps.sh || echo "  (custom maps skipped — check your connection)"
  CHANGED=1
fi

./add-skins.sh

IP=$(detect_public_ip)
if [ -z "$IP" ]; then
  echo "Could not detect public IPv4 — set PUBLIC_IP in .env."
  exit 1
fi
if ! printf '%s' "$IP" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
  echo "Detected IP '$IP' is not a valid IPv4 address."; exit 1
fi

if ! grep -qE "^[[:space:]]*IP:[[:space:]]*$IP([[:space:]]|\$)" docker-compose.yml; then
  perl -i -pe "s/^(\s*IP:\s*).*/\${1}$IP/" docker-compose.yml
  CHANGED=1
fi

USE_CADDY="${CS16_USE_CADDY:-true}"
case "$USE_CADDY" in
  false|FALSE|0|no|NO)
    COMPOSE_ARGS=()
    CHECK_SVCS=(cs16-auth cs16-proxy)
    docker compose --profile caddy rm -sf caddy >/dev/null 2>&1 || true
    ;;
  *)
    COMPOSE_ARGS=(--profile caddy)
    CHECK_SVCS=(cs16-auth cs16-proxy cs16-caddy)
    ;;
esac

if ! docker compose "${COMPOSE_ARGS[@]}" up -d --build ${CHANGED:+--force-recreate}; then
  echo "✗ docker compose up failed."; exit 1
fi

STARTED=$(docker inspect -f '{{.State.StartedAt}}' cs16-web 2>/dev/null)
[ -n "$STARTED" ] || { echo "✗ could not read cs16-web start time."; exit 1; }
deadline=$((SECONDS + 180))
until docker logs cs16-web --since "$STARTED" 2>&1 | grep -q "server started"; do
  if [ "$(docker inspect -f '{{.State.Running}}' cs16-web 2>/dev/null)" != "true" ]; then
    echo "✗ cs16-web is not running — recent logs:"; docker logs --tail 40 cs16-web 2>&1; exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "✗ timed out waiting for 'server started' — recent logs:"; docker logs --tail 40 cs16-web 2>&1; exit 1
  fi
  sleep 1
done

for svc in "${CHECK_SVCS[@]}"; do
  if [ "$(docker inspect -f '{{.State.Running}}' "$svc" 2>/dev/null)" != "true" ]; then
    echo "✗ $svc is not running — recent logs:"; docker logs --tail 30 "$svc" 2>&1; exit 1
  fi
done

echo ""
echo "  ✅ Server is up!"
echo ""
echo "  WebRTC Public IP : $IP (TCP/UDP 27018)"
echo "  Domain (HTTPS)   : https://$CS16_DOMAIN"
if [ "${#COMPOSE_ARGS[@]}" -eq 0 ]; then
  echo "  Local HTTP Proxy : http://127.0.0.1:${CS16_PROXY_PORT:-27016} (Caddy disabled; use VPS proxy)"
fi
echo "  Portal Redirect  : $PORTAL_URL"
echo ""
echo "  Open the game via your portal's Jogos tab."
echo "  Stop the server: ./stop.sh"
