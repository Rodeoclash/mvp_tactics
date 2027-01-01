#!/usr/bin/env bash
# Checks what the production image serves. Runs in the `smoke` container of
# compose.image.yaml, see `just image-smoke`.
set -euo pipefail

server=http://localhost:4000
# What a browser sends through the proxy, which ends TLS
public=(--header "Host: $PHX_HOST" --header "X-Forwarded-Proto: https")

# expect <what> <expected> <actual>
expect() {
  [[ $3 == "$2" ]] || { echo "FAILED $1: expected $2, got $3"; exit 1; }
  echo "ok $1: $3"
}

# status <path or url> [curl option...] prints the status code of the answer
status() {
  local path=$1
  shift
  curl --silent --output /dev/null --write-out '%{http_code}' --max-time 10 "$@" "$server$path"
}

# websocket <origin> prints the status code of the answer to a handshake. An accepted
# connection stays open until curl gives up
websocket() {
  status "/live/websocket?vsn=2.0.0" --http1.1 --max-time 2 \
    --header "Host: $PHX_HOST" --header "X-Forwarded-Proto: wss" --header "Origin: $1" \
    --header "Connection: Upgrade" --header "Upgrade: websocket" \
    --header "Sec-WebSocket-Version: 13" --header "Sec-WebSocket-Key: c21va2Utc21va2Utc21vaw==" || true
}

expect "/health/live" ok "$(curl --silent --max-time 10 "$server/health/live")"
expect "/ over https" 200 "$(status / "${public[@]}")"
expect "/ over http" 301 "$(status / --header "Host: $PHX_HOST")"

# The names with a digest, as the page links them
page=$(curl --silent --max-time 10 "${public[@]}" "$server/")
for kind in js css; do
  asset=$(grep --only-matching --extended-regexp "/assets/$kind/app-[0-9a-f]{32}\.$kind\?vsn=d" <<< "$page") ||
    { echo "FAILED: the page links no digested $kind"; exit 1; }
  expect "$asset" 200 "$(status "$asset" "${public[@]}")"
done
# As BODY_URL in assets/js/board/figures.ts
expect "/models/trooper.glb" 200 "$(status /models/trooper.glb "${public[@]}")"

expect "websocket from the public host" 101 "$(websocket "https://$PHX_HOST")"
expect "websocket from another host" 403 "$(websocket https://elsewhere.example)"
