#!/usr/bin/env bash
# ============================================================
# deploy.sh — Provision EC2 t4g.small (arm64, Sydney) + install OpenClaw
# Usage:  ./scripts/deploy.sh
# Requires: AWS CLI v2 configured, jq, ssh
# ============================================================

set -euo pipefail

# ── Resolve paths relative to this script ──────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(dirname "$SCRIPT_DIR")"

# ── Colours ────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[info]${RESET}  $*"; }
success() { echo -e "${GREEN}[ok]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[warn]${RESET}  $*"; }
die()     { echo -e "${RED}[error]${RESET} $*" >&2; exit 1; }

# ── Config (override via env or .env) ──────────────────────
REGION="${AWS_REGION:-ap-southeast-2}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t4g.small}"
AMI_ID="${AMI_ID:-}"           # auto-resolved if blank (arm64)
KEY_NAME="${KEY_NAME:-openclaw-key}"
KEY_FILE="${KEY_FILE:-${BASE_DIR}/openclaw-key.pem}"
SG_NAME="${SG_NAME:-openclaw-sg}"
INSTANCE_NAME="${INSTANCE_NAME:-openclaw-agent}"
VOLUME_SIZE="${VOLUME_SIZE:-30}"   # 30 GB = AWS free tier max
MY_IP="${MY_IP:-}"             # auto-detected if blank

# ── Load .env if present ────────────────────────────────────
if [[ -f "${BASE_DIR}/.env" ]]; then
  # shellcheck disable=SC1091
  set -a; source "${BASE_DIR}/.env"; set +a
  info "Loaded .env"
fi

# ── Preflight checks ────────────────────────────────────────
command -v aws  >/dev/null 2>&1 || die "AWS CLI not found. Install: https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html"
command -v ssh  >/dev/null 2>&1 || die "ssh not found"
command -v jq   >/dev/null 2>&1 || die "jq not found. Install: brew install jq  /  sudo apt install jq"

aws sts get-caller-identity --region "$REGION" >/dev/null 2>&1 \
  || die "AWS credentials not configured. Run: aws configure"

echo ""
echo -e "${BOLD}══════════════════════════════════════════════════${RESET}"
echo -e "${BOLD}  🦞 OpenClaw Agent — AWS EC2 Deploy              ${RESET}"
echo -e "${BOLD}  Region: $REGION  ·  Type: $INSTANCE_TYPE (arm64) ${RESET}"
echo -e "${BOLD}══════════════════════════════════════════════════${RESET}"
echo ""

# ── Agent name ────────────────────────────────────────────
if [[ -z "${AGENT_NAME:-}" ]]; then
  read -rp "Agent name (e.g. molty, jarvis, mybot): " AGENT_NAME
fi
# Sanitise: lowercase, replace spaces with hyphens, strip invalid chars
AGENT_NAME=$(echo "$AGENT_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-')
[[ -n "$AGENT_NAME" ]] || die "Agent name cannot be empty"
INSTANCE_NAME="openclaw-${AGENT_NAME}"
info "Agent name: ${BOLD}${AGENT_NAME}${RESET}  (instance tag: $INSTANCE_NAME)"
echo ""

# ── Resolve latest Ubuntu 24.04 arm64 AMI ──────────────────
if [[ -z "$AMI_ID" ]]; then
  info "Resolving latest Ubuntu 24.04 LTS arm64 AMI in $REGION..."
  AMI_ID=$(aws ec2 describe-images \
    --region "$REGION" \
    --owners 099720109477 \
    --filters \
      "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-arm64-server-*" \
      "Name=state,Values=available" \
      "Name=architecture,Values=arm64" \
    --query "sort_by(Images, &CreationDate)[-1].ImageId" \
    --output text)
  [[ -z "$AMI_ID" || "$AMI_ID" == "None" ]] && die "Could not resolve Ubuntu 24.04 arm64 AMI in $REGION"
  success "AMI: $AMI_ID"
fi

# ── Detect my public IP ────────────────────────────────────
if [[ -z "$MY_IP" ]]; then
  MY_IP=$(curl -sf https://checkip.amazonaws.com || echo "0.0.0.0")
  info "Detected your IP: $MY_IP"
fi
SSH_CIDR="${MY_IP}/32"
if [[ "$MY_IP" == "0.0.0.0" ]]; then
  SSH_CIDR="0.0.0.0/0"
  warn "Could not detect your IP — SSH is open to 0.0.0.0/0. Restrict security group later."
fi

# ── Key pair ───────────────────────────────────────────────
if aws ec2 describe-key-pairs --key-names "$KEY_NAME" --region "$REGION" >/dev/null 2>&1; then
  warn "Key pair '$KEY_NAME' already exists in AWS — skipping creation"
  [[ -f "$KEY_FILE" ]] || warn "$KEY_FILE not found locally. You may not be able to SSH in."
else
  info "Creating key pair: $KEY_NAME"
  aws ec2 create-key-pair \
    --key-name "$KEY_NAME" \
    --region "$REGION" \
    --query "KeyMaterial" \
    --output text > "$KEY_FILE"
  chmod 400 "$KEY_FILE"
  success "Key saved: $KEY_FILE"
fi

# ── Security group ─────────────────────────────────────────
SG_ID=$(aws ec2 describe-security-groups \
  --region "$REGION" \
  --filters "Name=group-name,Values=$SG_NAME" \
  --query "SecurityGroups[0].GroupId" \
  --output text 2>/dev/null || true)

if [[ -z "$SG_ID" || "$SG_ID" == "None" ]]; then
  info "Creating security group: $SG_NAME"
  SG_ID=$(aws ec2 create-security-group \
    --group-name "$SG_NAME" \
    --description "OpenClaw Agent - SSH + gateway access" \
    --region "$REGION" \
    --query "GroupId" \
    --output text)

  aws ec2 authorize-security-group-ingress \
    --group-id "$SG_ID" \
    --protocol tcp --port 22 --cidr "$SSH_CIDR" \
    --region "$REGION" >/dev/null

  success "Security group: $SG_ID (SSH from $SSH_CIDR)"
else
  warn "Security group '$SG_NAME' already exists: $SG_ID"
fi

# ── Launch instance ────────────────────────────────────────
info "Launching $INSTANCE_TYPE instance..."
INSTANCE_ID=$(aws ec2 run-instances \
  --region "$REGION" \
  --image-id "$AMI_ID" \
  --instance-type "$INSTANCE_TYPE" \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":$VOLUME_SIZE,\"VolumeType\":\"gp2\",\"DeleteOnTermination\":true}}]" \
  --tag-specifications \
    "ResourceType=instance,Tags=[{Key=Name,Value=$INSTANCE_NAME},{Key=Project,Value=openclaw-agent}]" \
  --query "Instances[0].InstanceId" \
  --output text)

success "Instance launched: $INSTANCE_ID"

# ── Wait for running + status checks ──────────────────────
info "Waiting for instance to reach running state..."
aws ec2 wait instance-running \
  --instance-ids "$INSTANCE_ID" --region "$REGION"

info "Waiting for status checks (1–2 min)..."
aws ec2 wait instance-status-ok \
  --instance-ids "$INSTANCE_ID" --region "$REGION"

# ── Get public IP ──────────────────────────────────────────
PUBLIC_IP=$(aws ec2 describe-instances \
  --instance-ids "$INSTANCE_ID" \
  --region "$REGION" \
  --query "Reservations[0].Instances[0].PublicIpAddress" \
  --output text)

success "Instance ready: $PUBLIC_IP"

# ── Save instance info ─────────────────────────────────────
cat > "${BASE_DIR}/.instance-info" << EOF
INSTANCE_ID=$INSTANCE_ID
PUBLIC_IP=$PUBLIC_IP
REGION=$REGION
KEY_FILE=$KEY_FILE
AGENT_NAME=$AGENT_NAME
EOF
success "Saved: ${BASE_DIR}/.instance-info"

# ── Remote install ─────────────────────────────────────────
info "Waiting 20s for SSH to become available..."
sleep 20

SSH_OPTS=(-i "$KEY_FILE" -o StrictHostKeyChecking=no -o ConnectTimeout=15)

info "Copying install script to instance..."
scp "${SSH_OPTS[@]}" "${SCRIPT_DIR}/install-openclaw.sh" ubuntu@"$PUBLIC_IP":/tmp/install-openclaw.sh

info "Running install script remotely (3–5 min)..."
ssh "${SSH_OPTS[@]}" ubuntu@"$PUBLIC_IP" \
  "chmod +x /tmp/install-openclaw.sh && /tmp/install-openclaw.sh"

# ── Summary ───────────────────────────────────────────────
echo ""
echo -e "${BOLD}${GREEN}══════════════════════════════════════════════════${RESET}"
echo -e "${BOLD}${GREEN}  ✓ OpenClaw deployed successfully!               ${RESET}"
echo -e "${BOLD}${GREEN}══════════════════════════════════════════════════${RESET}"
echo ""
echo -e "  Instance ID : ${BOLD}$INSTANCE_ID${RESET}"
echo -e "  Public IP   : ${BOLD}$PUBLIC_IP${RESET}"
echo -e "  Region      : ${BOLD}$REGION${RESET}"
echo -e "  Key file    : ${BOLD}$KEY_FILE${RESET}"
echo ""
echo -e "${BOLD}Next steps:${RESET}"
echo ""
echo -e "  1. Set your LLM provider and API key:"
echo -e "     ${CYAN}./scripts/configure-model.sh${RESET}"
echo ""
echo -e "  2. SSH in and connect a messaging channel:"
echo -e "     ${CYAN}ssh -i $KEY_FILE ubuntu@$PUBLIC_IP${RESET}"
echo -e "     ${CYAN}openclaw gateway status${RESET}"
echo -e "     Channels: https://docs.openclaw.ai/channels"
echo ""
echo -e "  3. Check daemon status:"
echo -e "     ${CYAN}ssh -i $KEY_FILE ubuntu@$PUBLIC_IP 'systemctl --user status openclaw-gateway'${RESET}"
echo ""
echo -e "  Docs: https://docs.openclaw.ai"
echo ""

# ── Offer to push to GitHub ────────────────────────────────
if command -v gh >/dev/null 2>&1; then
  echo -e "${BOLD}Push codebase to GitHub?${RESET}"
  echo -e "  Repo: ${CYAN}https://github.com/3w2026/openclaw-${AGENT_NAME}${RESET}"
  read -rp "  Create repo and push? [y/N] " PUSH_CONFIRM
  if [[ "$(echo "$PUSH_CONFIRM" | tr '[:upper:]' '[:lower:]')" == "y" ]]; then
    bash "${SCRIPT_DIR}/push-to-github.sh"
  else
    info "Skipped. Run later: ${CYAN}./scripts/push-to-github.sh${RESET}"
  fi
else
  warn "gh CLI not found — skipping GitHub push."
  warn "Install: https://cli.github.com  then run: ./scripts/push-to-github.sh"
fi
echo ""
