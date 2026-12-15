#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Temporary GitHub Actions helper: run the nx789j macOS NAC relay with a
# public WebSocket tunnel (cloudflared quick tunnel) and publish the tunnel
# endpoint as a commit status. Used for iDroid Apple Account sign-in testing.
set -euo pipefail

: "${RW_NAC_NONCE:?nonce required}"
: "${MINUTES:=90}"
: "${GH_TOKEN:?token required}"
: "${GITHUB_REPOSITORY:?repo required}"
: "${GITHUB_SHA:?commit sha required}"

comment() {
  jq -n --arg d "$1" '{state:"pending",context:"nac-relay",description:$d}' |
    curl -sS -X POST -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" -d @- \
      "https://api.github.com/repos/${GITHUB_REPOSITORY}/statuses/${GITHUB_SHA}" >/dev/null
}

mkdir -p build
./build/nac-relay --port 19836 >build/nac-relay.out 2>build/nac-relay.err &
RELAY_PID=$!
trap 'kill $RELAY_PID 2>/dev/null || true; [ -n "${BRIDGE_PID:-}" ] && kill $BRIDGE_PID 2>/dev/null || true; [ -n "${CF_PID:-}" ] && kill $CF_PID 2>/dev/null || true' EXIT
for i in $(seq 1 30); do grep -q "listening on" build/nac-relay.err && break; sleep 1; done
grep -q "listening on" build/nac-relay.err || { cat build/nac-relay.err; exit 1; }

# WebSocket <-> TCP bridge on 127.0.0.1:19900 -> relay 127.0.0.1:19836.
if ! command -v python3 >/dev/null 2>&1; then
  comment "NAC_RELAY_NO_PYTHON $(date -u +%FT%TZ)"
  exit 1
fi
python3 scripts/nac-ws-bridge.py >build/nac-ws-bridge.log 2>&1 &
BRIDGE_PID=$!
sleep 1
kill -0 "$BRIDGE_PID" 2>/dev/null || { cat build/nac-ws-bridge.log; comment "NAC_RELAY_BRIDGE_FAILED $(date -u +%FT%TZ)"; exit 1; }

# cloudflared quick tunnel (HTTP(S)/WebSocket, no account needed).
curl -fsSL -o build/cloudflared.tgz \
  https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-darwin-arm64.tgz
tar -xzf build/cloudflared.tgz -C build
CF=build/cloudflared
chmod +x "$CF"
"$CF" tunnel --url http://127.0.0.1:19900 --protocol http2 --no-autoupdate >build/cloudflared.log 2>&1 &
CF_PID=$!
HOST=""
for i in $(seq 1 60); do
  HOST="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' build/cloudflared.log | head -1 | sed 's#https://##' || true)"
  [ -n "$HOST" ] && break
  kill -0 "$CF_PID" 2>/dev/null || break
  sleep 1
done
if [ -z "$HOST" ]; then
  cat build/cloudflared.log
  comment "NAC_RELAY_TUNNEL_FAILED $(date -u +%FT%TZ)"
  exit 1
fi
comment "NAC_WS=wss://${HOST}/ws"

END=$((SECONDS + MINUTES * 60))
LAST_HB=$SECONDS
while [ "$SECONDS" -lt "$END" ]; do
  sleep 20
  if ! kill -0 "$RELAY_PID" 2>/dev/null; then comment "NAC_RELAY_DIED $(date -u +%FT%TZ)"; exit 1; fi
  if ! kill -0 "$BRIDGE_PID" 2>/dev/null; then comment "NAC_RELAY_DIED bridge $(date -u +%FT%TZ)"; exit 1; fi
  if ! kill -0 "$CF_PID" 2>/dev/null; then comment "NAC_RELAY_DIED tunnel $(date -u +%FT%TZ)"; exit 1; fi
  if [ $((SECONDS - LAST_HB)) -ge 300 ]; then
    LAST_HB=$SECONDS
    comment "NAC_RELAY_ALIVE $(date -u +%FT%TZ) host=${HOST}"
  fi
done
comment "NAC_RELAY_END $(date -u +%FT%TZ)"
