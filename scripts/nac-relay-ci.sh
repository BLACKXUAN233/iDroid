#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Temporary GitHub Actions helper: run the nx789j macOS NAC relay with a
# public TCP tunnel (bore.pub) and publish the tunnel endpoint as a commit
# status. Used for iDroid Apple Account sign-in testing only.
set -euo pipefail

: "${RW_NAC_NONCE:?nonce required}"
: "${MINUTES:=90}"
: "${GH_TOKEN:?token required}"
: "${GITHUB_REPOSITORY:?repo required}"
: "${GITHUB_SHA:?commit sha required}"

BORE_URL="https://github.com/ekzhang/bore/releases/download/v0.6.0/bore-v0.6.0-aarch64-apple-darwin.tar.gz"

comment() {
  jq -n --arg d "$1" '{state:"pending",context:"nac-relay",description:$d}' |
    curl -sS -X POST -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" -d @- \
      "https://api.github.com/repos/${GITHUB_REPOSITORY}/statuses/${GITHUB_SHA}" >/dev/null
}

mkdir -p build
./build/nac-relay --port 19836 >build/nac-relay.out 2>build/nac-relay.err &
RELAY_PID=$!
trap 'kill $RELAY_PID 2>/dev/null || true' EXIT
for i in $(seq 1 30); do grep -q "listening on" build/nac-relay.err && break; sleep 1; done
grep -q "listening on" build/nac-relay.err || { cat build/nac-relay.err; exit 1; }

curl -fsSL -o build/bore.tgz "$BORE_URL"
tar -xzf build/bore.tgz -C build
BORE="$(find build -maxdepth 2 -type f -name bore | head -1)"
chmod +x "$BORE"

start_bore() {
  "$BORE" local 19836 --to bore.pub >build/bore.log 2>&1 &
  BORE_PID=$!
  PORT=""
  for i in $(seq 1 40); do
    PORT="$(grep -oE 'bore\.pub:[0-9]+' build/bore.log | tail -1 | cut -d: -f2 || true)"
    [ -n "$PORT" ] && break
    sleep 1
  done
}

start_bore
if [ -z "$PORT" ]; then cat build/bore.log; comment "NAC_RELAY_BORE_FAILED $(date -u +%FT%TZ)"; exit 1; fi
comment "NAC_TUNNEL=bore.pub:${PORT}"
END=$((SECONDS + MINUTES * 60))
LAST_HB=$SECONDS
while [ "$SECONDS" -lt "$END" ]; do
  sleep 20
  if ! kill -0 "$RELAY_PID" 2>/dev/null; then comment "NAC_RELAY_DIED $(date -u +%FT%TZ)"; exit 1; fi
  if ! kill -0 "$BORE_PID" 2>/dev/null; then
    start_bore
    if [ -n "$PORT" ]; then comment "NAC_TUNNEL=bore.pub:${PORT}"; fi
  fi
  if [ $((SECONDS - LAST_HB)) -ge 300 ]; then
    LAST_HB=$SECONDS
    comment "NAC_RELAY_ALIVE $(date -u +%FT%TZ) port=${PORT}"
  fi
done
comment "NAC_RELAY_END $(date -u +%FT%TZ)"
