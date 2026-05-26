#!/usr/bin/env bash
# ============================================================
# configure-model.sh — Set OpenClaw LLM provider + API key
# Usage: ./scripts/configure-model.sh
# Requires: .instance-info (written by deploy.sh)
# ============================================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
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

SSH="ssh -i $KEY_FILE -o StrictHostKeyChecking=no ubuntu@$PUBLIC_IP"

echo ""
echo -e "${BOLD}════════════════════════════════════════════${RESET}"
echo -e "${BOLD}  🦞 OpenClaw — LLM Provider Configuration  ${RESET}"
echo -e "${BOLD}  Instance: $PUBLIC_IP                      ${RESET}"
echo -e "${BOLD}════════════════════════════════════════════${RESET}"
echo ""
echo -e "Select your LLM provider:"
echo -e "  ${BOLD}1${RESET}  Anthropic     (Claude — claude-sonnet-4-6, claude-opus-4)"
echo -e "  ${BOLD}2${RESET}  OpenAI        (GPT-4o, o3)"
echo -e "  ${BOLD}3${RESET}  OpenRouter    (access to 200+ models)"
echo -e "  ${BOLD}4${RESET}  DeepSeek      (deepseek-chat, deepseek-reasoner)"
echo -e "  ${BOLD}5${RESET}  Custom        (any OpenAI-compatible endpoint)"
echo ""
read -rp "Choice [1-5]: " CHOICE

case "$CHOICE" in
  1)
    PROVIDER="anthropic"
    echo ""
    echo -e "Available models: claude-sonnet-4-6, claude-opus-4, claude-haiku-4"
    read -rp "Model [claude-sonnet-4-6]: " MODEL
    MODEL="${MODEL:-claude-sonnet-4-6}"
    MODEL_STRING="anthropic/${MODEL}"
    read -rp "Anthropic API key (sk-ant-...): " -s API_KEY
    echo ""
    ENV_KEY="ANTHROPIC_API_KEY"
    ;;
  2)
    PROVIDER="openai"
    echo ""
    echo -e "Available models: gpt-4o, gpt-4o-mini, o3, o4-mini"
    read -rp "Model [gpt-4o]: " MODEL
    MODEL="${MODEL:-gpt-4o}"
    MODEL_STRING="openai/${MODEL}"
    read -rp "OpenAI API key (sk-...): " -s API_KEY
    echo ""
    ENV_KEY="OPENAI_API_KEY"
    ;;
  3)
    PROVIDER="openrouter"
    echo ""
    echo -e "Examples: anthropic/claude-sonnet-4-6, openai/gpt-4o, meta-llama/llama-3.3-70b-instruct"
    read -rp "Model string (provider/model-id): " MODEL_STRING
    [[ -n "$MODEL_STRING" ]] || die "Model string cannot be empty"
    read -rp "OpenRouter API key (sk-or-...): " -s API_KEY
    echo ""
    ENV_KEY="OPENROUTER_API_KEY"
    ;;
  4)
    PROVIDER="deepseek"
    echo ""
    echo -e "Available models: deepseek-chat, deepseek-reasoner"
    read -rp "Model [deepseek-chat]: " MODEL
    MODEL="${MODEL:-deepseek-chat}"
    MODEL_STRING="deepseek/${MODEL}"
    read -rp "DeepSeek API key (sk-...): " -s API_KEY
    echo ""
    ENV_KEY="DEEPSEEK_API_KEY"
    ;;
  5)
    PROVIDER="custom"
    read -rp "Base URL (e.g. https://my-llm.example.com/v1): " BASE_URL
    read -rp "Model string: " MODEL_STRING
    [[ -n "$MODEL_STRING" ]] || die "Model string cannot be empty"
    read -rp "API key: " -s API_KEY
    echo ""
    ENV_KEY="OPENAI_API_KEY"
    ;;
  *)
    die "Invalid choice: $CHOICE"
    ;;
esac

info "Writing config to instance ($PUBLIC_IP)..."

# Escape values for safe injection into remote shell
ESCAPED_MODEL=$(printf '%s' "$MODEL_STRING" | sed "s/'/'\\\\''/g")
ESCAPED_KEY=$(printf '%s' "$API_KEY" | sed "s/'/'\\\\''/g")

# Build the new openclaw.json on the remote instance using jq
if [[ "$PROVIDER" == "custom" ]]; then
  ESCAPED_URL=$(printf '%s' "$BASE_URL" | sed "s/'/'\\\\''/g")
  $SSH bash << REMOTE
set -euo pipefail
export NVM_DIR="\$HOME/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && . "\$NVM_DIR/nvm.sh"

CONFIG="\$HOME/.openclaw/openclaw.json"
jq --arg model '${ESCAPED_MODEL}' \
   --arg key   '${ESCAPED_KEY}' \
   --arg url   '${ESCAPED_URL}' \
   '.agent.model = \$model | .auth.custom.apiKey = \$key | .auth.custom.baseUrl = \$url' \
   "\$CONFIG" > "\$CONFIG.tmp" && mv "\$CONFIG.tmp" "\$CONFIG"
chmod 600 "\$CONFIG"
echo "Config updated."
systemctl --user restart openclaw-gateway && echo "Gateway restarted."
REMOTE
else
  $SSH bash << REMOTE
set -euo pipefail
export NVM_DIR="\$HOME/.nvm"
[ -s "\$NVM_DIR/nvm.sh" ] && . "\$NVM_DIR/nvm.sh"

CONFIG="\$HOME/.openclaw/openclaw.json"
jq --arg model '${ESCAPED_MODEL}' \
   --arg key   '${ESCAPED_KEY}' \
   --arg env   '${ENV_KEY}' \
   '.agent.model = \$model | .auth[env_var].apiKey = \$key' \
   --arg env_var '${PROVIDER}' \
   "\$CONFIG" > "\$CONFIG.tmp" && mv "\$CONFIG.tmp" "\$CONFIG"
chmod 600 "\$CONFIG"
echo "Config updated."
systemctl --user restart openclaw-gateway && echo "Gateway restarted."
REMOTE
fi

echo ""
success "Model set to: $MODEL_STRING"
success "Gateway restarted on $PUBLIC_IP"
echo ""
echo -e "${BOLD}Verify with:${RESET}"
echo -e "  ssh -i $KEY_FILE ubuntu@$PUBLIC_IP 'openclaw gateway status'"
echo ""
