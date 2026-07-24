# ============================================
# SFAAM NEWS V34 — Railway Deployment Dockerfile
# --------------------------------------------
# V34 FIX: Previous CMD used shell form `uvicorn ... --port ${PORT:-8000}`.
# Under Railway's Docker runtime, $PORT is expanded by /bin/sh at container
# start. That worked in MOST cases but failed when:
#   - Railway passed an empty PORT (e.g. during a healthcheck probe)
#   - Railway passed a non-numeric PORT (e.g. "tcp://0.0.0.0:5432")
#   - The shell form was overridden by an alternate ENTRYPOINT
# The new approach: delegate to `bash start.sh`, which sanitizes PORT
# (handles tcp:// URLs, empty strings, out-of-range ints, non-numeric junk)
# and only then execs uvicorn with a guaranteed-numeric --port value.
# ============================================

FROM python:3.11-slim

# ── Set working directory ──
WORKDIR /app

# ── Set Python env vars for production ──
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# ── Install system dependencies ──
# gcc + libpq-dev: needed to build asyncpg
# libxml2-dev + libxslt-dev: needed to build lxml
# curl: needed for HEALTHCHECK
# tini: tiny init system to properly handle signals (SIGTERM)
# bash: required by start.sh (slim image ships dash only by default)
RUN apt-get update && apt-get install -y --no-install-recommends \
        gcc \
        g++ \
        libpq-dev \
        libxml2-dev \
        libxslt-dev \
        libffi-dev \
        curl \
        tini \
        bash \
    && rm -rf /var/lib/apt/lists/*

# ── Copy requirements first (better Docker layer caching) ──
COPY requirements.txt .

# ── Install Python dependencies ──
RUN pip install --no-cache-dir -r requirements.txt

# ── Copy application code ──
COPY . .

# ── Ensure static directories exist (defensive) ──
RUN mkdir -p static/images static/css static/js

# ── Ensure start.sh is executable (in case Windows unzip lost the +x bit) ──
RUN chmod +x start.sh

# ── Health check (Railway uses this) ──
# Uses $PORT which Railway injects at runtime. We pass it through bash -c so
# the shell expands $PORT before curl runs.
HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD curl -fsS "http://localhost:${PORT:-8000}/health" || exit 1

# ── Railway injects $PORT at runtime; we do NOT hardcode EXPOSE ──
# (EXPOSE is just documentation — Railway ignores it and routes traffic to
# whatever port the app actually listens on, which is $PORT.)
EXPOSE 8000

# ── Use tini for proper signal handling (clean container shutdown) ──
ENTRYPOINT ["/usr/bin/tini", "--"]

# ── Start the app via start.sh ──
# exec form so Docker doesn't wrap it in /bin/sh -c (which would re-introduce
# the shell-quoting issues we're trying to avoid). start.sh itself runs under
# bash and resolves PORT safely.
CMD ["bash", "start.sh"]
