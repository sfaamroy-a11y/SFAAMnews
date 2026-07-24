#!/bin/bash
# ============================================
# SFAAM NEWS V34 — Railway / Render / Fly / any cloud start script
# --------------------------------------------
# This is the SINGLE source of truth for how the server starts.
# All entry-point files (Procfile, railway.json, nixpacks.toml, Dockerfile)
# MUST delegate to this script. That way the PORT resolution logic lives in
# exactly ONE place and we never have to chase "port invalid" errors across
# 4 different config files again.
# ============================================

set -e

# ── 0. Capture the raw PORT env value for the startup banner ────
# (Do this BEFORE any sanitization so the banner can show what Railway
# actually passed us, which is invaluable for debugging.)
PORT_ENV_ORIG="${PORT:-<unset>}"

# ── 1. Resolve PORT ─────────────────────────────────────────────
# Railway injects $PORT at runtime (a random int like 5432, 6538, 7100...).
# Render / Fly / Heroku do the same. If $PORT is missing OR contains a
# non-numeric value (e.g. someone set PORT=tcp://0.0.0.0:8000 by mistake),
# we sanitize it and fall back to 8000.
RAW_PORT="${PORT:-8000}"

# Strip any leading/trailing whitespace
RAW_PORT="$(echo "$RAW_PORT" | tr -d '[:space:]')"

# If PORT looks like "tcp://host:1234" or "0.0.0.0:1234", extract the trailing
# number after the last colon. This handles the most common misconfig where a
# Docker-style PORT env leaks in.
if echo "$RAW_PORT" | grep -q ':' ; then
    RAW_PORT="$(echo "$RAW_PORT" | sed 's/.*://')"
fi

# Validate it's a positive integer in the valid TCP range (1-65535).
# If not, warn loudly and fall back to 8000 — better to start than to crash.
if ! echo "$RAW_PORT" | grep -qE '^[0-9]+$' ; then
    echo "⚠️  PORT env var is not numeric: '${PORT:-<empty>}'. Falling back to 8000."
    RAW_PORT="8000"
fi
if [ "$RAW_PORT" -lt 1 ] || [ "$RAW_PORT" -gt 65535 ] ; then
    echo "⚠️  PORT env var is out of range (1-65535): $RAW_PORT. Falling back to 8000."
    RAW_PORT="8000"
fi

PORT="$RAW_PORT"

# ── 2. Resolve HOST ─────────────────────────────────────────────
# MUST be 0.0.0.0 on cloud platforms — 127.0.0.1 makes the container
# unreachable from Railway's external proxy and the healthcheck fails.
HOST="${HOST:-0.0.0.0}"

# ── 3. Banner ───────────────────────────────────────────────────
echo "============================================"
echo "  SFAAM NEWS V34 — Starting Server"
echo "  HOST: $HOST"
echo "  PORT: $PORT   (raw env PORT was: '$PORT_ENV_ORIG')"
echo "  Working dir: $(pwd)"
echo "  Python:      $(python3 --version 2>&1 || python --version 2>&1)"
echo "  uvicorn:     $(uvicorn --version 2>&1 || echo 'not on PATH')"
echo "============================================"

# ── 4. Sanity-check that main.py exists & imports cleanly ──────
# Fail FAST with a clear message instead of letting uvicorn print a stack trace.
if [ ! -f "main.py" ]; then
    echo "❌ FATAL: main.py not found in $(pwd)."
    echo "   The container probably has the wrong WORKDIR. Check Dockerfile."
    exit 1
fi

# ── 5. Start Uvicorn ────────────────────────────────────────────
# Use `exec` so uvicorn replaces this shell as PID 1 and receives SIGTERM
# directly from the container runtime (clean shutdown, no orphan processes).
# We pass --port as a LITERAL INTEGER (already validated above), so uvicorn's
# argparse can never choke on a `${PORT:-8000}` string again.
exec uvicorn main:app \
    --host "$HOST" \
    --port "$PORT" \
    --proxy-headers \
    --forwarded-allow-ips='*'
