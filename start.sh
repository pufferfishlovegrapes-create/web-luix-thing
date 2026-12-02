#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
set -u

node /app/web/.output/server/index.mjs &
web_pid=$!
node /app/wisp-server/src/index.mjs &
wisp_pid=$!
caddy run --config /app/proxy/Caddyfile --adapter caddyfile &
caddy_pid=$!

terminate() {
	kill -TERM "$web_pid" "$wisp_pid" "$caddy_pid" 2>/dev/null || true
	wait "$web_pid" "$wisp_pid" "$caddy_pid" 2>/dev/null || true
}

trap terminate INT TERM
wait -n "$web_pid" "$wisp_pid" "$caddy_pid"
status=$?
terminate
exit "$status"
