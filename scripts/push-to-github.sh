#!/usr/bin/env bash
# ============================================================
# push-to-github.sh — Create GitHub repo and push openclaw-aws-deploy
# Usage: ./scripts/push-to-github.sh
# Requires: gh CLI authenticated, .instance-info (written by deploy.sh)
# Repo target: https://github.com/3w2026/openclaw-<AGENT_NAME>
# ============================================================

set -euo pipefail

GREEN='\033[0;32m'; CYAN='\033[0;36m'; YELLOW='\033[1;33m'
RED='\033[0;31m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[info]${RESET}  $*"; }
success() { echo -e "${GREEN}[ok]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET}  $*"; }
die()     { echo -e "${RED}[error]${RESET} $*" >&2; exit 1; }

# ── Load instance info ─────────────────────────────────────
[[ -f .instance-info ]] || die ".instance-info not found. Run deploy.sh first."
# shellcheck disable=SC1091
source .instance-info

[[ -n "${AGENT_NAME:-}" ]] || die "AGENT_NAME not set in .instance-info"

GITHUB_ORG="3w2026"
REPO_NAME="openclaw-${AGENT_NAME}"
REPO_URL="https://github.com/${GITHUB_ORG}/${REPO_NAME}"

echo ""
echo -e "${BOLD}════════════════════════════════════════════${RESET}"
echo -e "${BOLD}  🦞 OpenClaw — Push to GitHub              ${RESET}"
echo -e "${BOLD}════════════════════════════════════════════${RESET}"
echo ""
echo -e "  Repo   : ${CYAN}${REPO_URL}${RESET}"
echo -e "  Agent  : ${BOLD}${AGENT_NAME}${RESET}"
echo ""

# ── Preflight ──────────────────────────────────────────────
command -v gh  >/dev/null 2>&1 || die "gh CLI not found. Install: https://cli.github.com"
command -v git >/dev/null 2>&1 || die "git not found"

gh auth status >/dev/null 2>&1 \
  || die "gh CLI not authenticated. Run: gh auth login"

# ── Permission gate ────────────────────────────────────────
read -rp "Create ${REPO_URL} and push? [y/N] " CONFIRM
[[ "$(echo "$CONFIRM" | tr '[:upper:]' '[:lower:]')" == "y" ]] || { info "Aborted — nothing was pushed."; exit 0; }

# ── Create GitHub repo ────────────────────────────────────
info "Creating repo ${GITHUB_ORG}/${REPO_NAME}..."
if gh repo view "${GITHUB_ORG}/${REPO_NAME}" >/dev/null 2>&1; then
  warn "Repo already exists — skipping creation"
else
  gh repo create "${GITHUB_ORG}/${REPO_NAME}" \
    --public \
    --description "🦞 OpenClaw agent: ${AGENT_NAME} — AWS EC2 deployment kit" \
    --confirm 2>/dev/null \
    || gh repo create "${GITHUB_ORG}/${REPO_NAME}" \
         --public \
         --description "🦞 OpenClaw agent: ${AGENT_NAME} — AWS EC2 deployment kit"
  success "Repo created: ${REPO_URL}"
fi

# ── Git init / configure remote ───────────────────────────
if [[ ! -d .git ]]; then
  info "Initialising git repository..."
  git init
  git branch -M main
fi

# Add or update remote
if git remote get-url origin >/dev/null 2>&1; then
  CURRENT_REMOTE=$(git remote get-url origin)
  if [[ "$CURRENT_REMOTE" != "https://github.com/${GITHUB_ORG}/${REPO_NAME}.git" \
     && "$CURRENT_REMOTE" != "git@github.com:${GITHUB_ORG}/${REPO_NAME}.git" ]]; then
    warn "Remote 'origin' points to $CURRENT_REMOTE — updating to $REPO_URL"
    git remote set-url origin "https://github.com/${GITHUB_ORG}/${REPO_NAME}.git"
  fi
else
  git remote add origin "https://github.com/${GITHUB_ORG}/${REPO_NAME}.git"
fi

# ── Stage and commit ──────────────────────────────────────
info "Staging files..."
git add -A

# Only commit if there are changes
if git diff --cached --quiet; then
  info "Nothing new to commit — already up to date"
else
  COMMIT_MSG="deploy(${AGENT_NAME}): initial openclaw EC2 deployment kit"
  git commit -m "$COMMIT_MSG"
  success "Committed: $COMMIT_MSG"
fi

# ── Push ──────────────────────────────────────────────────
info "Pushing to ${REPO_URL}..."
git push -u origin main

echo ""
success "════════════════════════════════════════════════════"
success "  Codebase pushed to GitHub!                       "
success "════════════════════════════════════════════════════"
echo ""
echo -e "  ${BOLD}${REPO_URL}${RESET}"
echo ""
