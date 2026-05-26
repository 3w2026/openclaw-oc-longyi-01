---
name: openclaw-ec2-deploy
description: >-
  Deploy OpenClaw personal AI assistant to a new AWS EC2 instance. Use whenever
  the user asks to "deploy openclaw on AWS", "install openclaw on EC2", "set up
  a new openclaw server", "provision openclaw on free tier", "launch openclaw on
  AWS", "new openclaw instance", or any similar phrasing involving deploying or
  installing OpenClaw on AWS/EC2. This skill manages the full lifecycle:
  provisioning a t4g.small free-tier arm64 instance in ap-southeast-2, installing
  OpenClaw via npm, configuring the gateway daemon, and connecting an LLM provider.
---

> **User-level skill** — Install by copying to `~/.claude/skills/openclaw-ec2-deploy/SKILL.md`.
> Once placed there it is available in all VS Code workspaces for GitHub Copilot agent mode.
>
> ```bash
> mkdir -p ~/.claude/skills/openclaw-ec2-deploy
> cp skill/SKILL.md ~/.claude/skills/openclaw-ec2-deploy/SKILL.md
> ```

# OpenClaw EC2 Deploy

Deploys OpenClaw Personal AI Assistant (`npm install -g openclaw@latest`) to AWS EC2
using shell scripts. The deployment kit lives at `AWS_VM/openclaw-aws-deploy/` in the workspace.

## Key constants

| | |
|---|---|
| **Instance** | t4g.small (ARM64/Graviton2, 2 GB RAM, free tier eligible) |
| **Region** | ap-southeast-2 (Sydney) |
| **OS** | Ubuntu 24.04 LTS (arm64) |
| **AMI filter** | `ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-arm64-server-*` |
| **Storage** | 30 GB gp2 (AWS free tier max) |
| **Gateway port** | 18789 |
| **Config** | `~/.openclaw/openclaw.json` |
| **Workspace** | `~/.openclaw/workspace/` |
| **Daemon** | systemd user service `openclaw-gateway` |
| **Node** | Node 24 via nvm |
| **Install** | `npm install -g openclaw@latest` |

## Deployment kit

```
AWS_VM/openclaw-aws-deploy/
├── scripts/
│   ├── deploy.sh              # EC2 provisioner — run this first
│   ├── install-openclaw.sh    # Remote bootstrap (called by deploy.sh)
│   ├── configure-model.sh     # Interactive LLM provider + API key setup
│   └── update-openclaw.sh     # Upgrade openclaw on running instance
├── config/
│   ├── env.example            # AWS variable overrides (copy to .env)
│   └── openclaw.json.example  # Gateway config template
└── .instance-info             # Written by deploy.sh after provisioning
```

## Deployment workflow

### Step 1 — Prerequisites

Verify these are available locally before starting:

```bash
aws --version                    # AWS CLI v2
aws sts get-caller-identity      # Confirms credentials are configured
jq --version                     # jq (brew install jq / apt install jq)
ssh -V                           # OpenSSH
```

### Step 2 — Prepare environment

```bash
cd AWS_VM/openclaw-aws-deploy
cp config/env.example .env
# Edit .env if you need to override region, key name, instance type, etc.
# The defaults (t4g.small, ap-southeast-2, 30 GB) match the free tier.
```

### Step 3 — Provision EC2 + install OpenClaw

```bash
chmod +x scripts/*.sh
./scripts/deploy.sh
```

`deploy.sh` will:
1. Resolve the latest Ubuntu 24.04 arm64 AMI in ap-southeast-2
2. Create key pair `openclaw-key.pem` (SSH restricted to your current IP)
3. Create security group `openclaw-sg`
4. Launch t4g.small instance with 30 GB gp2
5. Wait for instance status checks to pass
6. Copy `install-openclaw.sh` to the instance and run it remotely
7. Write `.instance-info` with instance ID, public IP, region, key path

Install takes **3–5 minutes**. Node 24 + openclaw + daemon setup happen automatically.

### Step 4 — Configure your LLM

```bash
./scripts/configure-model.sh
```

SSHes in and writes `provider`, `model`, and `apiKey` into `~/.openclaw/openclaw.json`,
then restarts the gateway daemon. Supported providers: `anthropic`, `openai`, `openrouter`.

### Step 5 — Connect a messaging channel

SSH into the instance and set up your channel:

```bash
source .instance-info
ssh -i "$KEY_FILE" ubuntu@"$PUBLIC_IP"
# On the instance:
openclaw gateway status
```

Docs for specific channels: https://docs.openclaw.ai/channels
(WhatsApp, Telegram, Discord, Slack, Signal, iMessage, and more)

### Step 6 — Verify the daemon

```bash
source .instance-info
ssh -i "$KEY_FILE" ubuntu@"$PUBLIC_IP" \
  "systemctl --user status openclaw-gateway"
```

## Updating OpenClaw

```bash
./scripts/update-openclaw.sh
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `aws: command not found` | Install AWS CLI v2 from aws.amazon.com/cli |
| `jq: command not found` | `brew install jq` or `sudo apt install jq` |
| AMI not found | Confirm region is ap-southeast-2; arm64 filter requires Ubuntu-provided AMI |
| `Permission denied (publickey)` | Check `KEY_FILE` path in `.instance-info` matches local `.pem` |
| Gateway not starting | `journalctl --user -u openclaw-gateway -n 50` on the instance |
| `Cannot find module` | SSH in and re-run `npm install -g openclaw@latest` |
| Model auth error | Re-run `./scripts/configure-model.sh` with the correct API key |
| t4g.small not free tier | Verify your AWS account is within the 12-month free tier window |

## If the kit is missing

If `AWS_VM/openclaw-aws-deploy/` does not exist, recreate it using the script
specifications in `references/scripts-spec.md` bundled with this skill.
