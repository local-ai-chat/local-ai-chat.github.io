#!/usr/bin/env bash
# ===========================================================================
#  Local AI Chat — One-Command Installer
#  Usage: curl -fsSL https://local-ai-chat.github.io/install.sh | bash
# ===========================================================================
set -euo pipefail

BOLD='\033[1m'; DIM='\033[2m'; GREEN='\033[32m'; YELLOW='\033[33m'
RED='\033[31m'; CYAN='\033[36m'; NC='\033[0m'

header() {
  echo ""
  echo -e "  ${CYAN}::${NC}  ${BOLD}Local AI Chat Installer${NC}  ${CYAN}::${NC}"
  echo ""
}

succeed() { echo -e "  $1 ${GREEN}[$2]${NC}"; }
warn()    { echo -e "  ${YELLOW}$1${NC}"; }
fail()    { echo -e "  ${RED}$1${NC}"; exit 1; }

PROJECT_DIR=""
if [ -d "$(cd "$(dirname "$0")" && pwd)/backend" ]; then
  PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
elif [ -d "$HOME/local-ai-chat" ]; then
  PROJECT_DIR="$HOME/local-ai-chat"
elif [ -d "$(pwd)/backend" ]; then
  PROJECT_DIR="$(pwd)"
else
  PROJECT_DIR="$HOME/local-ai-chat"
fi

# ── Header ──
header

# ── Step 1: Detect OS ──
echo -e "  ${DIM}Detecting system...${NC}"
OS="$(uname -s)"
ARCH="$(uname -m)"
case "$OS" in
  Linux)   PKG_MGR="";;
  *)       fail "Unsupported OS: $OS. Linux required.";;
esac

if command -v apt &>/dev/null; then
  PKG_INSTALL="sudo apt install -y"
elif command -v dnf &>/dev/null; then
  PKG_INSTALL="sudo dnf install -y"
elif command -v pacman &>/dev/null; then
  PKG_INSTALL="sudo pacman -S --noconfirm"
else
  PKG_INSTALL=""
  warn "No known package manager found. You may need to install deps manually."
fi
succeed "OS" "$OS / $ARCH"

# ── Step 2: Python ──
PY=""
for cmd in python3 python; do
  if command -v "$cmd" &>/dev/null && "$cmd" --version 2>&1 | grep -qE '^Python 3\.(1[0-9]|[2-9][0-9])'; then
    PY="$cmd"; break
  fi
done
if [ -z "$PY" ]; then
  if [ -n "$PKG_INSTALL" ]; then
    warn "Python 3.10+ not found. Installing..."
    $PKG_INSTALL python3 python3-pip python3-venv
    PY=python3
  else
    fail "Python 3.10+ required. Install it first: https://python.org"
  fi
fi
succeed "Python" "$($PY --version 2>&1 | cut -d' ' -f2)"

# ── Step 3: Install Ollama ──
if command -v ollama &>/dev/null; then
  succeed "Ollama" "$(ollama --version 2>&1 | grep -oP '\d+\.\d+\.\d+' || echo 'installed')"
else
  echo -e "  ${YELLOW}Installing Ollama...${NC}"
  curl -fsSL https://ollama.com/install.sh | sh
  succeed "Ollama" "installed"
fi

# ── Step 4: Start Ollama ──
if ! curl -sf http://localhost:11434/api/tags >/dev/null 2>&1; then
  echo -e "  ${YELLOW}Starting Ollama...${NC}"
  if command -v systemctl &>/dev/null; then
    sudo systemctl enable ollama --now 2>/dev/null || true
  else
    ollama serve &
  fi
  for i in $(seq 1 15); do
    sleep 2
    if curl -sf http://localhost:11434/api/tags >/dev/null 2>&1; then break; fi
    if [ "$i" -eq 15 ]; then fail "Ollama failed to start. Run: ollama serve"; fi
  done
fi
succeed "Ollama" "running"

# ── Step 5: Model selection ──
echo ""
echo -e "  ${CYAN}::${NC}  Model Selection ${CYAN}::${NC}"
echo "  Which model do you want?"
echo "    1) Full — dolphin-mistral + dolphin-llama3 (8.8GB total, best quality)"
echo "    2) Lite — dolphin-mistral only              (4.1GB, good quality, fast)"
echo ""
MODEL_CHOICE=""
while [ -z "$MODEL_CHOICE" ]; do
  echo -n "  Answer [1/2]: "
  read -r ans
  case "$ans" in
    1|full|Full|FULL) MODEL_CHOICE="full";;
    2|lite|Lite|LITE) MODEL_CHOICE="lite";;
    *) echo -e "  ${YELLOW}Please enter 1 or 2${NC}";;
  esac
done

pull_model() {
  local name="$1"
  echo -n "  Downloading $name...    "
  if ollama list 2>/dev/null | grep -q "$name"; then
    echo -e "${GREEN}[already present]${NC}"
  else
    ollama pull "$name" 2>&1
    echo -e "           ${GREEN}[done]${NC}"
  fi
}

pull_model "dolphin-mistral"
if [ "$MODEL_CHOICE" = "full" ]; then
  pull_model "dolphin-llama3"
fi

# ── Step 6: Create project dir if needed ──
if [ ! -d "$PROJECT_DIR" ]; then
  mkdir -p "$PROJECT_DIR"
fi
cd "$PROJECT_DIR"

# ── Step 7: Clone/create project files ──
if [ ! -f "$PROJECT_DIR/start.sh" ]; then
  echo -e "  ${YELLOW}Setting up project...${NC}"
  if command -v git &>/dev/null; then
    if git clone https://github.com/jayharsha/local-ai-chatbot.git "$PROJECT_DIR" 2>/dev/null; then
      succeed "Project" "cloned"
    else
      warn "Clone failed, creating minimal setup..."
    fi
  fi
fi

# ── Step 8: Virtual env + deps ──
if [ -d "$PROJECT_DIR/venv" ]; then
  succeed "venv" "exists"
else
  $PY -m venv "$PROJECT_DIR/venv"
  succeed "venv" "created"
fi
source "$PROJECT_DIR/venv/bin/activate"

if $PY -c "import fastapi, uvicorn, ollama" 2>/dev/null; then
  succeed "deps" "installed"
else
  echo -e "  ${YELLOW}Installing Python deps...${NC}"
  if [ -f "$PROJECT_DIR/backend/requirements.txt" ]; then
    pip install -q -r "$PROJECT_DIR/backend/requirements.txt"
  else
    pip install -q fastapi uvicorn ollama ddgs httpx sse-starlette
  fi
  succeed "deps" "installed"
fi

# ── Step 9: Create .env ──
if [ ! -f "$PROJECT_DIR/.env" ]; then
  cat > "$PROJECT_DIR/.env" << 'EOF'
HOST=0.0.0.0
PORT=8000
FAST_MODEL=dolphin-mistral
QUALITY_MODEL=dolphin-llama3
TEMPERATURE=0.1
EOF
fi

# ── Step 10: Start server ──
echo ""
echo -e "  ${CYAN}::${NC}  ${BOLD}Starting server...${NC}  ${CYAN}::${NC}"
cd "$PROJECT_DIR/backend"
export OLLAMA_FLASH_ATTENTION=1
export OLLAMA_KEEP_ALIVE=-1

echo ""
LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}' || echo "localhost")
echo -e "  ${CYAN}Open:${NC}  ${BOLD}http://${LOCAL_IP}:8000${NC}"
echo -e "  ${CYAN}Chat:${NC}  http://localhost:8000"
echo ""
echo -e "  ${DIM}Press Ctrl+C to stop${NC}"
echo ""

exec uvicorn main:app --reload --host 0.0.0.0 --port 8000
