#!/usr/bin/env bash
# ==============================================================================
# Lyria RealTime + Lyria 3 / 3.5 + FlowMusic + Codex GitHub Codespaces Setup
# ==============================================================================
# Idempotent bootstrap script for GitHub Codespaces & local Linux/macOS.
# Usage:
#   bash scripts/setup-lyria-codespaces.sh [--check] [--skip-codex] [--with-python-mcp]
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CHECK_ONLY=false
SKIP_CODEX=false
WITH_PYTHON_MCP=false

for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=true ;;
    --skip-codex) SKIP_CODEX=true ;;
    --with-python-mcp) WITH_PYTHON_MCP=true ;;
    -h|--help)
      echo "Usage: bash scripts/setup-lyria-codespaces.sh [--check] [--skip-codex] [--with-python-mcp]"
      exit 0
      ;;
    *)
      echo "Unknown flag: $arg" >&2
      exit 1
      ;;
  esac
done

log()  { printf "\033[1;36m[setup]\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[warn]\033[0m  %s\n" "$*"; }
ok()   { printf "\033[1;32m[ok]\033[0m    %s\n" "$*"; }

# ------------------------------------------------------------------------------
# 1. Environment & Runtime Checks
# ------------------------------------------------------------------------------
log "Checking system prerequisites in $ROOT_DIR..."

for cmd in git node npm; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
done

NODE_MAJOR="$(node -p "process.versions.node.split('.')[0]")"
if [ "$NODE_MAJOR" -lt 20 ]; then
  echo "Node.js >= 20 is required (found $(node -v))." >&2
  exit 1
fi
ok "Node.js $(node -v), npm $(npm -v), git $(git --version | awk '{print $3}')"

if [ "$CHECK_ONLY" = true ]; then
  log "Running in --check mode (no packages will be installed)."
  [ -n "${GEMINI_API_KEY:-}" ] && ok "GEMINI_API_KEY is set in environment." || warn "GEMINI_API_KEY is not set (add it in GitHub Codespaces Secrets)."
  [ -n "${OPENAI_API_KEY:-}" ] && ok "OPENAI_API_KEY is set in environment." || warn "OPENAI_API_KEY is not set (required for Codex CLI unless logged in via 'codex login')."
  [ -n "${FLOWMUSIC_API_KEY:-}" ] && ok "FLOWMUSIC_API_KEY is set in environment." || warn "FLOWMUSIC_API_KEY is not set (optional; falls back to Lyria via @google/genai)."
  command -v codex >/dev/null 2>&1 && ok "Codex CLI installed: $(codex --version 2>/dev/null || echo 'available')" || warn "Codex CLI not installed yet."
  exit 0
fi

# ------------------------------------------------------------------------------
# 2. Optional Audio System Tools (ffmpeg for stem/PCM conversion)
# ------------------------------------------------------------------------------
if ! command -v ffmpeg >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1 && [ "$(id -u)" -eq 0 -o -n "${CODESPACES:-}" ]; then
    log "Installing ffmpeg for audio processing..."
    if command -v sudo >/dev/null 2>&1; then
      sudo apt-get update -qq && sudo apt-get install -y -qq ffmpeg >/dev/null
    else
      apt-get update -qq && apt-get install -y -qq ffmpeg >/dev/null
    fi
    ok "ffmpeg installed."
  else
    warn "ffmpeg not found; skipping automatic install (install manually if needed for WAV/MP3 stem transcoding)."
  fi
else
  ok "ffmpeg already installed."
fi

# ------------------------------------------------------------------------------
# 3. Node.js Dependencies & @google/genai (Lyria RealTime + Lyria 3/3.5)
# ------------------------------------------------------------------------------
log "Installing Node.js dependencies..."
if [ -f package-lock.json ]; then
  npm ci --no-audit --no-fund
else
  npm install --no-audit --no-fund
fi

log "Ensuring @google/genai SDK supports Lyria RealTime & Lyria 3 models..."
npm install --no-save @google/genai@latest --no-audit --no-fund >/dev/null 2>&1 || true
ok "Node dependencies installed."

# ------------------------------------------------------------------------------
# 4. Environment File (.env) Bootstrap
# ------------------------------------------------------------------------------
if [ ! -f .env ] && [ -f .env.example ]; then
  cp .env.example .env
  ok "Created .env from .env.example (populate via GitHub Codespaces Secrets or local .env)."
elif [ -f .env ]; then
  ok "Existing .env preserved."
fi

mkdir -p output/tracks

# ------------------------------------------------------------------------------
# 5. OpenAI Codex CLI + FlowMusic/Lyria MCP Wiring for Codespaces Editor
# ------------------------------------------------------------------------------
if [ "$SKIP_CODEX" = false ]; then
  if ! command -v codex >/dev/null 2>&1; then
    log "Installing OpenAI Codex CLI (@openai/codex)..."
    npm install -g @openai/codex --no-audit --no-fund || warn "Global @openai/codex install failed; you can run 'npx @openai/codex' instead."
  else
    ok "Codex CLI already installed."
  fi

  CODEX_DIR="${HOME}/.codex"
  CODEX_CONFIG="${CODEX_DIR}/config.toml"
  mkdir -p "$CODEX_DIR"

  if [ ! -f "$CODEX_CONFIG" ] || ! grep -q '\[mcp_servers\.flowmusic\]' "$CODEX_CONFIG"; then
    log "Registering FlowMusic + Lyria MCP server in $CODEX_CONFIG..."
    cat >> "$CODEX_CONFIG" <<EOF

[mcp_servers.flowmusic]
command = "node"
args = ["${ROOT_DIR}/scripts/flowmusic-mcp.mjs"]
EOF
    ok "Registered mcp_servers.flowmusic in Codex config."
  else
    ok "Codex mcp_servers.flowmusic already configured."
  fi
fi

# ------------------------------------------------------------------------------
# 6. Optional Python MCP / FlowMusic Bridge
# ------------------------------------------------------------------------------
if [ "$WITH_PYTHON_MCP" = true ]; then
  if command -v python3 >/dev/null 2>&1; then
    log "Setting up Python virtual environment (.venv) with google-genai & mcp..."
    python3 -m venv .venv
    # shellcheck disable=SC1091
    source .venv/bin/activate
    pip install --quiet --upgrade pip google-genai mcp httpx
    ok "Python environment ready at .venv/"
  else
    warn "python3 not found; skipping --with-python-mcp."
  fi
fi

# ------------------------------------------------------------------------------
# 7. Typecheck & Production Build Verification
# ------------------------------------------------------------------------------
log "Verifying TypeScript compilation & Vite/Server build..."
npx tsc --noEmit
npm run build
ok "Build succeeded."

# ------------------------------------------------------------------------------
# 8. Final Codespaces Readiness Summary
# ------------------------------------------------------------------------------
echo ""
ok "Lyria RealTime + FlowMusic + Codex Codespaces environment is ready!"
echo "  - Start Studio Server (port 3000): npm run dev"
echo "  - Launch Codex CLI in Codespaces:  codex"
echo "  - FlowMusic/Lyria MCP Server:      node scripts/flowmusic-mcp.mjs"
echo ""
if [ -z "${GEMINI_API_KEY:-}" ]; then
  warn "GEMINI_API_KEY is unset. Add it in GitHub -> Settings -> Codespaces -> Secrets."
fi
if [ -z "${OPENAI_API_KEY:-}" ]; then
  warn "OPENAI_API_KEY is unset. Add it to Codespaces Secrets or run 'codex login'."
fi
