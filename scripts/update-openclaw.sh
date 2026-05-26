#!/usr/bin/env bash
# ============================================================
# update-openclaw.sh — Upgrade OpenClaw to latest version
# Usage: ./scripts/update-openclaw.sh
# Requires: .instance-info (written by deploy.sh)
# ============================================================

set -euo pipefail

GREEN='\033[0;32m'; CYAN='\033[0;36m'; RED='\033[0;31m'
BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[info]${RESET}  $*"; }
success() { echo -e "${GREEN}[ok]${RESET}    $*"; }
die()     { echo -e "${RED}[error]${RESET} $*" >&2; exit 1; }

# ── Load instance info ─────────────────────────────────────
[[ -f .instance-info ]] || die ".instance-info not found. Run deploy.sh first."
# shellcheck disable=SC1091
source .instance-info

[[ -n "${PUBLIC_IP:-}" ]] || die "PUBLIC_IP not set in .instance-info"
[[ -n "${KEY_FILE:-}" ]]  || die "KEY_FILE not set in .instance-info"
[[ -f "$KEY_FILE" ]]      || die "Key file not found: $KEY_FILE"

echo ""
echo -e "${BOLD}════════════════════════════════════════${RESET}"
echo -e "${BOLD}  🦞 OpenClaw — Update                  ${RESET}"
echo -e "${BOLD}  Instance: $PUBLIC_IP                  ${RESET}"
echo -e "${BOLD}════════════════════════════════════════${RESET}"
echo ""

info "Stopping openclaw-gateway service..."
ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no ubuntu@"$PUBLIC_IP" \
  "systemctl --user stop openclaw-gateway && echo 'Service stopped.'"

info "Installing openclaw@latest..."
ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no ubuntu@"$PUBLIC_IP" bash << 'REMOTE'
set -euo pipefail
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"

OLD_VER=$(openclaw --version 2>/dev/null || echo "unknown")
npm install -g openclaw@latest
NEW_VER=$(openclaw --version 2>/dev/null || echo "unknown")
echo "Updated: $OLD_VER → $NEW_VER"
REMOTE

info "Restarting openclaw-gateway service..."
ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no ubuntu@"$PUBLIC_IP" \
  "systemctl --user start openclaw-gateway && echo 'Service started.'"

sleep 3

STATUS=$(ssh -i "$KEY_FILE" -o StrictHostKeyChecking=no ubuntu@"$PUBLIC_IP" \
  "systemctl --user is-active openclaw-gateway 2>/dev/null || echo 'unknown'")

echo ""
if [[ "$STATUS" == "active" ]]; then
  success "openclaw-gateway is running (status: $STATUS)"
else
  echo -e "\033[1;33m[warn]\033[0m  Service status: $STATUS"
  echo -e "  Check logs: ssh -i $KEY_FILE ubuntu@$PUBLIC_IP 'journalctl --user -u openclaw-gateway -n 30'"
fi
echo ""
