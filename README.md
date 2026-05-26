# OpenClaw AWS Deploy

One-command deployment kit for [OpenClaw](https://github.com/openclaw/openclaw) — a personal AI assistant gateway — on an AWS EC2 free-tier instance.

## What it does

- Provisions an **Ubuntu 24.04 arm64** (`t4g.small`) EC2 instance in `ap-southeast-2` (Sydney)
- Installs Node 24 via nvm and `openclaw` via npm
- Creates and enables a **systemd user service** (`openclaw-gateway`) that starts automatically on boot
- Gateway listens on port **18789**
- Connects your LLM provider of choice (Anthropic, OpenAI, OpenRouter, DeepSeek, or any custom OpenAI-compatible endpoint)

## Prerequisites

| Tool | Install |
|---|---|
| AWS CLI v2 | [docs.aws.amazon.com](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) |
| `aws configure` | Run once with your IAM credentials |
| `jq` | `brew install jq` / `sudo apt install jq` |
| `ssh` | Comes with macOS/Linux |

## Quick start

```bash
git clone https://github.com/3w2026/openclaw-aws-deploy.git
cd openclaw-aws-deploy

# 1. Deploy EC2 + install OpenClaw
./scripts/deploy.sh

# 2. Configure your LLM provider + API key
./scripts/configure-model.sh

# 3. Access your agent at http://<EC2-IP>:18789
```

`deploy.sh` will:
1. Prompt for an **agent name** (e.g. `jarvis`, `molty`) — used as the instance tag and GitHub repo name
2. Auto-detect your public IP and lock the security group to it
3. Create a key pair (`openclaw-key.pem`) and security group if they don't already exist
4. Launch the instance, wait for it to pass status checks, and run the full install remotely
5. Save connection details to `.instance-info`
6. Offer to push this codebase to `github.com/3w2026/openclaw-<name>`

## Configuration

Copy `config/env.example` to `.env` to override defaults:

```bash
cp config/env.example .env
```

| Variable | Default | Description |
|---|---|---|
| `AWS_REGION` | `ap-southeast-2` | AWS region |
| `INSTANCE_TYPE` | `t4g.small` | Must be arm64-compatible |
| `VOLUME_SIZE` | `30` | GB (30 = free tier max) |
| `KEY_NAME` | `openclaw-key` | EC2 key pair name |
| `KEY_FILE` | `./openclaw-key.pem` | Local path to private key |
| `SG_NAME` | `openclaw-sg` | Security group name |
| `AMI_ID` | *(auto)* | Leave blank for latest Ubuntu 24.04 arm64 |
| `MY_IP` | *(auto)* | Your public IP for SSH/gateway access |

## LLM providers

Run `./scripts/configure-model.sh` after deploy to interactively set your provider:

| # | Provider | Default model |
|---|---|---|
| 1 | Anthropic | `claude-sonnet-4-6` |
| 2 | OpenAI | `gpt-4o` |
| 3 | OpenRouter | *(manual)* |
| 4 | DeepSeek | `deepseek-chat` |
| 5 | Custom (OpenAI-compatible) | *(manual)* |

## Scripts

| Script | Purpose |
|---|---|
| `scripts/deploy.sh` | Provision EC2 + install OpenClaw end-to-end |
| `scripts/configure-model.sh` | Set LLM provider, model, and API key via SSH |
| `scripts/update-openclaw.sh` | Upgrade OpenClaw on a running instance |
| `scripts/push-to-github.sh` | Create `3w2026/openclaw-<name>` repo and push |

## Security

- SSH (port 22) and gateway (port 18789) are restricted to your detected public IP only
- `.env` and `*.pem` files are gitignored — never commit them
- API keys are written to `~/.openclaw/openclaw.json` on the remote instance only

## Updating

```bash
./scripts/update-openclaw.sh
```

Stops the service, runs `npm install -g openclaw@latest`, and restarts.
