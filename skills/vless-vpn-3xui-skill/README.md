# vless-vpn-3xui-skill

An [Agent Skill](https://agentskills.io/specification) that walks an agent
(Claude Code, Cursor, OpenCode, and anything else that reads `SKILL.md`)
through deploying a personal **VLESS Reality** VPN on
[3x-ui](https://github.com/MHSanaei/3x-ui), on Azure or GCP, with an optional
**UK static ISP SOCKS5** egress proxy that you buy yourself.

This repository is a starting point, not a battle-tested appliance. **It has
not been run end-to-end against a live VM and a real ISP proxy.** Read
[references/api-and-unverified.md](references/api-and-unverified.md) before
you treat the API scripts as proven. The setup is for personal use; you are
responsible for following the law and the terms of your cloud and proxy
providers.

The Reality / client-compatibility lessons (empty mldsa65 fields, donor
vetting, "export URL used the panel hostname", keys changing silently
invalidates old links) come from
[sniki.dev — Setting up a personal VLESS VPN on GCP with XTLS-Reality](https://www.sniki.dev/posts/vless-vpn-gcp-setup/).
That guide uses Docker-pinned 3x-ui `v2.9.4` plus Cloudflare WARP. This skill
uses the official **systemd** installer pinned to **3x-ui v3.11.0**
(Xray-core v26.10.21, released 25 October 2026) and an optional ISP proxy
instead of WARP.

## What you get

- A Debian 12 VM (or reuse of one you already have)
- Firewall: SSH from your IP, TCP 443. The panel stays off the public
  internet (SSH tunnel).
- VLESS + XTLS-Reality on 443 (`xtls-rprx-vision`)
- Optional SOCKS5 outbound tagged `iproyal`, first in the outbound list, with
  `geoip:private` → `direct`
- A `vless://` link plus a QR code
- A short client test checklist

## Requirements / Dependencies

- Operator machine: `ssh` + an SSH public key, `curl`, `python3`, `jq`
- **Cloud: the `az` (Azure) or `gcloud` (Google Cloud) CLI** is the default.
  It's scriptable and you can read every create command before it runs; the
  `create-vm-*.sh` scripts use it. Optional alternatives:
  [Azure MCP Server](https://github.com/microsoft/mcp/tree/main/servers/Azure.Mcp.Server),
  Google's [gcloud MCP server](https://github.com/googleapis/gcloud-mcp), or
  the managed Compute Engine MCP server (`https://compute.googleapis.com/mcp`).
- **What the cloud is used for**: the VM, its public IP, and the NSG / VPC
  firewall rules.
- **Auth**: `az login` + `az account set --subscription "<name>"`, or
  `gcloud auth login` + `gcloud config set project <id>`.
- **Least privilege**: not Owner. Azure Contributor scoped to the resource
  group; GCP Compute Instance Admin (v1) + Compute Security Admin on the
  project.
- **Preflight**: `scripts/cloud-preflight.sh azure|gcp` is read-only. It
  checks the CLI is installed, you're logged in, and the subscription/project
  is the expected one (`AZURE_SUBSCRIPTION` / `GCP_PROJECT` in `.env`). It
  prints the identity and subscription/project (names only). The create
  scripts run it first and stop if it fails.

After setup, manage the server with
[vless-vpn-3xui-ops](../vless-vpn-3xui-ops/): users, routing, backups,
upgrades, key rotation, drift, and cloud snapshot/firewall/resize/IP rotation.
Every action is shown as a card and needs your go.

Want a residential IP **without** paying for a third-party static ISP proxy?
Use the companion skill
[glinet-3xui-residential-exit](../glinet-3xui-residential-exit/) to route your
3x-ui egress through your own home GL.iNet router (e.g. GL-MT5000 Brume 3) over
a VLESS reverse tunnel.

## Install the skill

This skill lives in the [snikidev/skills](https://github.com/snikidev/skills)
monorepo at `skills/vless-vpn-3xui-skill/`. Clone the monorepo once and link
the folder into the skills directory of the agent you use. The folder name must
stay `vless-vpn-3xui-skill` so it matches the `name` field in `SKILL.md`.

```bash
git clone https://github.com/snikidev/skills.git ~/src/snikidev-skills
S=~/src/snikidev-skills/skills/vless-vpn-3xui-skill

# Claude Code (user-level)
mkdir -p ~/.claude/skills && ln -s "$S" ~/.claude/skills/vless-vpn-3xui-skill

# Cursor (user-level)
mkdir -p ~/.cursor/skills && ln -s "$S" ~/.cursor/skills/vless-vpn-3xui-skill

# OpenCode / OpenChamber (user-level)
mkdir -p ~/.config/opencode/skills && ln -s "$S" ~/.config/opencode/skills/vless-vpn-3xui-skill
```

Copy the folder instead of linking it if you want to pin a version. Run the
scripts from inside `skills/vless-vpn-3xui-skill/` (they resolve `templates/`
relative to their own folder).

Project-local copies also work: `.claude/skills/`, `.cursor/skills/`, or
`.opencode/skills/` in the repo you are working in. Cursor and OpenCode will
often also pick up skills from `~/.claude/skills/`.

Then ask the agent to deploy a VLESS Reality VPN (and mention Azure or GCP,
and whether you have an ISP proxy). It should load this skill and follow
`SKILL.md`.

You can also run the scripts yourself; they do not require an agent.

## Human step: the proxy

The agent can do everything except pay for the proxy. If you want destination
sites to see a UK ISP IP rather than a cloud IP:

1. Buy a **static / dedicated ISP** proxy yourself (IPRoyal ISP Proxies, UK
   London, is the usual recommendation). A 24-hour trial is cheaper than
   guessing.
2. Do **not** buy rotating residential bandwidth billed per GB.
3. Some ISP products, including Decodo's, only allow destination ports 80,
   443, 563, 8443, and 43. That is enough for ordinary HTTPS through this
   VLESS (TCP 443) setup, but not for plain DNS, WebRTC STUN, SSH, or most
   UDP. Choose a proxy without that restriction if you need those.
4. Paste host, port, username, and password into the agent or a local `.env`.
   Never commit them.

Details: [references/human-proxy-step.md](references/human-proxy-step.md).

If you skip this, the VPN still works; `ipinfo.io` will show the VM IP.

## Scripted path (no agent)

```bash
cp .env.example .env          # edit locally, do not commit
./scripts/create-vm-azure.sh  # or ./scripts/create-vm-gcp.sh
./scripts/remote-setup.sh debian@VM_IP
./scripts/ssh-tunnel-panel.sh debian@VM_IP   # leave running

# another terminal, after sourcing credentials from the VM:
export PANEL_BASE_URL=http://127.0.0.1:2053/<webBasePath>
export XUI_API_TOKEN=...
mkdir -p out && chmod 700 out
python3 scripts/configure-inbounds.py --state-out out/state.json

# only if you have proxy details:
python3 scripts/add-proxy-outbound.py
./scripts/verify-egress.sh

PUBLIC_IP=VM_IP STATE_FILE=out/state.json ./scripts/make-links.sh
```

`scripts/lib.sh` is sourced by the bash scripts. Python helpers
(`xui_api.py`, `configure-inbounds.py`, `add-proxy-outbound.py`,
`render_links.py`) use the standard library only.

## Security notes

- Keep the 3x-ui panel off the public internet. Use
  `scripts/ssh-tunnel-panel.sh`. Credentials live in
  `/etc/x-ui/install-result.env` on the VM (mode 600).
- Do not commit `.env`, proxy credentials, `out/state.json`, or QR codes
  that encode live keys.
- Leave inbound listen IPs empty on Azure/GCP; the public address is typically
  NAT'd and Xray cannot bind it directly.
- Regenerating Reality keys or recreating an inbound invalidates old
  `vless://` links with no obvious error. Re-run `make-links.sh`.
- Provider terms (cloud and proxy) usually forbid resale, torrents, and
  sometimes use from particular jurisdictions. Read them. This is not legal
  advice.

## Layout

```
SKILL.md                         # agent instructions (this is the skill)
README.md
LICENSE                          # MIT
.env.example
scripts/                         # operator + VM scripts (incl. cloud-preflight.sh)
templates/                       # SOCKS outbound / routing snippets
references/                      # proxy buying, API notes, Reality donors
```

## Licence

MIT. See [LICENSE](LICENSE).
