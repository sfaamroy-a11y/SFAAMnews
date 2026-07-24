# CHANGELOG V34 — Railway "port 8000 invalid" Fix

Date: 2026-07-24
Project: SFAAM NEWS PRO 1

---

## Summary

This patch fixes the **Railway deployment failure** where the deploy logs
reported something like `port 8000 invalid` (or `argument --port: invalid
int value: '${PORT:-8000}'`) and the website failed to start.

---

## ROOT CAUSE

Railway injects a random `$PORT` at **runtime** (e.g. 5432, 6538, 7100).
The container MUST listen on whatever value `$PORT` has at startup. The
previous code tried to do this with the shell expression
`${PORT:-8000}` in **four different files**:

```conf
Procfile:        web: sh -c 'uvicorn main:app --host 0.0.0.0 --port ${PORT:-8000}'
railway.toml:    startCommand = "sh -c 'uvicorn ... --port ${PORT:-8000}'"
nixpacks.toml:   cmd = "uvicorn ... --port ${PORT:-8000}"
Dockerfile:      CMD uvicorn ... --port ${PORT:-8000}
```

This worked in **most** cases, but broke in three specific scenarios:

1. **Nixpacks builder does NOT always run the `[start] cmd` through a login
   shell.** When that happened, `${PORT:-8000}` was passed to uvicorn as a
   LITERAL string. Uvicorn's argparse then tried to do
   `int("${PORT:-8000}")`, which raised:
   ```
   error: argument --port: invalid int value: '${PORT:-8000}'
   ```
   → uvicorn exits with code 1 → Railway marks the deploy as failed.

2. **`railway.toml` is the WRONG filename.** Railway's modern schema reader
   looks for `railway.json`. The existing `railway.toml` was being silently
   ignored on many accounts, so the `startCommand` and `healthcheckPath`
   never took effect — Railway fell back to its default healthcheck which
   hits `/` instead of `/health`, and the default start command which doesn't
   pass `$PORT` correctly.

3. **Some Railway accounts pass a non-numeric `$PORT`** during the very first
   deploy probe (e.g. an empty string, or in rare cases a Docker-style
   `tcp://0.0.0.0:5432` value). The previous code passed whatever it got
   straight to `int()`, which crashed.

The user paraphrased all three failure modes as **"port 8000 invalid"**.

---

## THE FIX — Single Source of Truth

All four entry-point files now delegate to **`bash start.sh`**, which is the
single source of truth for how the server starts. `start.sh` does:

1. Reads `$PORT` (defaults to 8000).
2. Strips whitespace.
3. If it contains a `:`, extracts the trailing number (handles
   `tcp://0.0.0.0:5432` → `5432`).
4. Validates it's a positive integer in the TCP range (1-65535).
5. If anything is wrong, **warns loudly and falls back to 8000** instead of
   crashing. Better to start on the wrong port than to not start at all.
6. Validates that `main.py` exists in the current directory (so a bad
   `WORKDIR` in Docker fails fast with a clear message).
7. `exec`s uvicorn with the validated integer — uvicorn's argparse can
   never choke again.

### Files changed

| File | Change |
|------|--------|
| `start.sh` | Rewrote to be the single source of truth. Sanitizes PORT, validates main.py exists, execs uvicorn with a guaranteed-numeric --port. |
| `Procfile` | Simplified to `web: bash start.sh`. |
| `railway.json` | **NEW.** Correct filename for Railway's modern schema reader. Uses `bash start.sh` as startCommand, `/health` as healthcheckPath, 300s timeout, ON_FAILURE restart with 10 retries. |
| `railway.toml` | Kept as fallback. Updated `startCommand` to `bash start.sh`. |
| `nixpacks.toml` | `[start] cmd` now `bash start.sh`. Build phase adds `chmod +x start.sh`. |
| `Dockerfile` | `CMD` is now `["bash", "start.sh"]` (exec form, no shell wrapping). Added `bash` to apt deps. Added `chmod +x start.sh` after `COPY`. HEALTHCHECK still uses `${PORT:-8000}` but through `bash -c` so it expands correctly. |
| `main.py` | (a) `__main__` block now defensively parses PORT — handles non-numeric, empty, and `host:port` formats. (b) Bumped `app` version to 34.0. (c) Startup log now says `V34 LIVE`. (d) `/health` reports `version: 34.0`. |

### Defensive layers

The fix has **three independent layers of defense** so that even if one layer
fails, the app still starts:

1. **`start.sh`** — sanitizes PORT before uvicorn ever sees it.
2. **`main.py` `__main__`** — if someone runs `python main.py` directly (no
   start.sh), the same sanitization runs in Python.
3. **uvicorn `--port` is always a validated integer** by the time it reaches
   argv.

---

## Verification

To verify locally before deploying:

```bash
# 1. Should start on 9000
PORT=9000 bash start.sh

# 2. Should start on 8000 (default fallback)
unset PORT
bash start.sh

# 3. Should start on 5432 (extracts port from tcp:// URL)
PORT=tcp://0.0.0.0:5432 bash start.sh

# 4. Should warn and fall back to 8000 (non-numeric)
PORT=abc bash start.sh

# 5. Should warn and fall back to 8000 (out of range)
PORT=99999 bash start.sh

# 6. Should warn and fall back to 8000 (empty)
PORT= bash start.sh
```

All six cases should print the banner and start uvicorn without crashing.

---

## Deployment Steps

1. Unzip `sfaam-news-pro-fixed-v34.zip`.
2. Push to your GitHub repo (or upload to Railway directly).
3. In Railway, click **Deploy**.
4. Watch the deploy logs — you should see:
   ```
   ============================================
     SFAAM NEWS V34 — Starting Server
     HOST: 0.0.0.0
     PORT: <some number>
     ...
   ============================================
   ```
   followed by the normal uvicorn startup messages.
5. Once deployed, visit `/health` — should return JSON with
   `"version": "34.0"`.

If the deploy still fails, the new logs will tell you EXACTLY which step
failed (PORT value, working directory, Python version, uvicorn presence)
instead of the cryptic "port invalid" error.

---

## Files in this delivery

```
sfaam-news-pro-fixed-v34/
├── main.py             (V34 — defensive PORT parsing + version bump)
├── start.sh            (V34 — single source of truth, PORT sanitizer)
├── Procfile            (V34 — delegates to bash start.sh)
├── railway.json        (V34 — NEW, correct filename for Railway)
├── railway.toml        (V34 — fallback, delegates to bash start.sh)
├── nixpacks.toml       (V34 — delegates to bash start.sh)
├── Dockerfile          (V34 — exec form CMD ["bash","start.sh"])
├── CHANGELOG_V34.md    (this file)
└── ... (all other files unchanged from V33)
```
