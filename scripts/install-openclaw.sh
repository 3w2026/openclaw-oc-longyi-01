#!/usr/bin/env bash
# ============================================================
# install-openclaw.sh — Bootstrap OpenClaw on Ubuntu 24.04 arm64
# Runs remotely on the EC2 instance via deploy.sh.
# Can also be run manually: bash install-openclaw.sh
# ============================================================

set -euo pipefail

GREEN='\033[0;32m'; CYAN='\033[0;36m'; YELLOW='\033[1;33m'
RED='\033[0;31m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[info]${RESET}  $*"; }
success() { echo -e "${GREEN}[ok]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET}  $*"; }
die()     { echo -e "${RED}[error]${RESET} $*" >&2; exit 1; }

echo ""
echo -e "${BOLD}════════════════════════════════════════${RESET}"
echo -e "${BOLD}  🦞 OpenClaw — Bootstrap Installer     ${RESET}"
echo -e "${BOLD}════════════════════════════════════════${RESET}"
echo ""

# ── System update ──────────────────────────────────────────
info "Updating system packages..."
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq
sudo apt-get install -y -qq curl git wget jq build-essential
success "System packages ready"

# ── Swap file (1 GB — helpful buffer on 2 GB RAM t4g.small) ─
if [[ ! -f /swapfile ]]; then
  info "Creating 1 GB swap file..."
  sudo fallocate -l 1G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  success "Swap file enabled"
fi

# ── nvm + Node 24 ──────────────────────────────────────────
export NVM_DIR="$HOME/.nvm"
if [[ ! -d "$NVM_DIR" ]]; then
  info "Installing nvm..."
  curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
fi

# Load nvm in this non-interactive shell
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
command -v nvm >/dev/null 2>&1 || die "nvm failed to load"

info "Installing Node 24..."
nvm install 24
nvm use 24
nvm alias default 24
success "Node $(node --version) ready"

# ── Install OpenClaw ───────────────────────────────────────
info "Installing openclaw@latest..."
npm install -g openclaw@latest --prefer-offline 2>/dev/null || npm install -g openclaw@latest
command -v openclaw >/dev/null 2>&1 || die "openclaw command not found after install"
OC_VERSION=$(openclaw --version 2>/dev/null || echo "unknown")
success "OpenClaw $OC_VERSION installed"

# ── Resolve user ID for systemd ──────────────────────────
USER_ID="$(id -u)"

# ── Create openclaw config directory ──────────────────────
info "Creating ~/.openclaw config directory..."
mkdir -p "$HOME/.openclaw/workspace"
chmod 700 "$HOME/.openclaw"

# ── Write minimal base config ──────────────────────────────
# Full config reference: https://docs.openclaw.ai/gateway/configuration
if [[ ! -f "$HOME/.openclaw/openclaw.json" ]]; then
  cat > "$HOME/.openclaw/openclaw.json" << 'JSON'
{
  "agent": {
    "model": "anthropic/claude-sonnet-4-6"
  }
}
JSON
  chmod 600 "$HOME/.openclaw/openclaw.json"
  success "Config written: ~/.openclaw/openclaw.json"
fi

# ── Persist nvm in .bashrc ────────────────────────────────
if ! grep -q 'NVM_DIR' "$HOME/.bashrc" 2>/dev/null; then
  cat >> "$HOME/.bashrc" << 'BASHRC'

# nvm
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
BASHRC
fi

# ── Enable systemd user linger (services start at boot) ───
sudo loginctl enable-linger "$(whoami)" 2>/dev/null \
  || warn "Could not enable linger — services won't auto-start on reboot"

export XDG_RUNTIME_DIR="/run/user/${USER_ID}"
mkdir -p "$HOME/.config/systemd/user"

# ── Create launcher script (wraps nvm environment) ────────
cat > "$HOME/.openclaw/launch-gateway.sh" << LAUNCHER
#!/usr/bin/env bash
export NVM_DIR="\$HOME/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && \\. "\$NVM_DIR/nvm.sh"
exec openclaw gateway --port 18789
LAUNCHER
chmod +x "$HOME/.openclaw/launch-gateway.sh"

# ── Create systemd user service ───────────────────────────
info "Installing openclaw-gateway systemd service..."
cat > "$HOME/.config/systemd/user/openclaw-gateway.service" << EOF
[Unit]
Description=OpenClaw Gateway
After=network.target network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=$HOME/.openclaw/launch-gateway.sh
Restart=on-failure
RestartSec=10
Environment=HOME=$HOME
Environment=XDG_RUNTIME_DIR=/run/user/${USER_ID}

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable openclaw-gateway
systemctl --user start openclaw-gateway
sleep 3

if systemctl --user is-active --quiet openclaw-gateway; then
  success "openclaw-gateway service is running"
else
  warn "Service did not start — check: journalctl --user -u openclaw-gateway -n 30"
  warn "You may need to set a valid model/API key first: see configure-model.sh"
fi

# ── Summary ───────────────────────────────────────────────
echo ""
success "═══════════════════════════════════════════════════"
success "  OpenClaw installed and daemon configured!        "
success "═══════════════════════════════════════════════════"
echo ""
echo -e "${BOLD}What to do next (from your local machine):${RESET}"
echo ""
echo -e "  1. ${BOLD}Set your LLM provider and API key:${RESET}"
echo -e "     ./scripts/configure-model.sh"
echo ""
echo -e "  2. ${BOLD}Connect a messaging channel:${RESET}"
echo -e "     ssh -i <key.pem> ubuntu@<PUBLIC_IP>"
echo -e "     openclaw gateway status"
echo -e "     https://docs.openclaw.ai/channels"
echo ""
echo -e "  3. ${BOLD}Check service status:${RESET}"
echo -e "     systemctl --user status openclaw-gateway"
echo -e "     journalctl --user -u openclaw-gateway -n 50"
echo ""
echo -e "  Docs: https://docs.openclaw.ai"
echo ""
