---
name: glinet-3xui-residential-exit
description: >-
  Turn a GL.iNet GL-MT5000 (Brume 3) or other ARM64 OpenWrt/GL.iNet router
  behind home NAT/CGNAT into a self-hosted residential exit node for a 3x-ui
  v3.11.0 (Xray-core v25.3.6+) VPS using VLESS Simplified Reverse Proxy.
  Replaces paid residential or ISP proxies by either routing existing VLESS-Reality
  clients out through the home router or exposing authenticated SOCKS5/HTTP
  proxy endpoints on the VPS. Strict approval mode: every action prints a card,
  reads require approval before touching live hosts, and every write is a dry
  run with a plan id until the user explicitly approves execution. Use when
  using a home GL.iNet router + 3x-ui VPS as a residential exit. Not for initial
  3x-ui VPS provisioning (use vless-vpn-3xui-skill) or general day-2 user ops
  (use vless-vpn-3xui-ops).
license: MIT
metadata:
  author: snikidev
  version: "0.1.0"
  xui_pin: v3.11.0
  xray_min: v25.3.6
---

# GL.iNet GL-MT5000 + 3x-ui Residential Exit

Route remote traffic through your own home residential ISP using a **GL.iNet
GL-MT5000 (Brume 3)** behind home NAT/CGNAT and an existing **3x-ui** VPS —
no home port forwarding, no firmware flashing, and no paid residential proxy
subscription.

```text
Remote App / VPN Client
  │  (HTTP/SOCKS5 user:pass  OR  existing VLESS-Reality-443)
  ▼
3x-ui VPS (Public IP)
  ├── Routing: proxy/VLESS inbound ──▶ outboundTag "home-exit"
  └── VLESS-Reality reverse inbound (dedicated UUID, reverse.tag = "home-exit")
        ▲
        │  Outbound VLESS tunnel dialed FROM the GL-MT5000 (NAT/CGNAT-safe)
        │
GL-MT5000 (Brume 3, alongside stock GL.iNet Firmware 4.9)
  ├── /usr/bin/xray + /etc/xray-bridge/config.json (/etc/init.d/xray-bridge)
  ├── Blocks RFC1918 + loopback (192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, 127.0.0.0/8)
  └── Routes remaining traffic out "direct" ──▶ Home Residential ISP IP
```

Companion to [vless-vpn-3xui-skill](../vless-vpn-3xui-skill/) (VPS setup),
[vless-vpn-3xui-ops](../vless-vpn-3xui-ops/) (day-2 panel ops), and
[openwrt-vless-travel-router](../openwrt-vless-travel-router/) (OpenWrt travel
router client with kill switch & optional geo-DNS blocking).

---

## Strict Approval Protocol (Mandatory)

**No action without human approval.** You are touching a live home router and a
live VPN server. The user stays in control of every single step.

Before **every** action (even read-only probes against the router or VPS),
show the user an Action Card and **wait for an explicit go** ("yes", "go",
"proceed"). Never chain multiple live actions without stopping between them.

```text
━━━━ ACTION 2/5: Configure 3x-ui reverse portal & SOCKS5 inbound ━━━━
What & why:   Add VLESS-Reality reverse listener (home-exit) and SOCKS5 inbound
Transport:    panel HTTP API via SSH tunnel -> 127.0.0.1:2053/<path>
Endpoint/cmd: POST /panel/api/xray/update, POST /panel/api/inbounds/add, POST /panel/api/server/restartXrayService
Credential:   env XUI_API_TOKEN from ~/.config/glinet-exit/.env
Mode:         WRITE (DRY RUN)
Rollback:     python3 scripts/vps-configure-reverse.py rollback --snapshot ~/.config/glinet-exit/snapshots/<file>.json
Changes:
  + template inbound: vless-bridge-in (port 8443, VLESS+Reality, reverse.tag=home-exit)
  + panel inbound:    socks (port 1080, auth=password)
  + routing rule:     inboundTag [inbound-1080] -> outboundTag home-exit
Plan id:      a1b2c3d4e5f6
Remaining after this:
  - open VPS firewall ports (human/cloud step)
  - install xray-bridge on GL-MT5000
  - verify residential exit IP and LAN block
```

### Hard Rules

1. **Dry run first on every write.** Both `vps-configure-reverse.py` and
   `router-install-bridge.sh` default to **dry run**. They print the card,
   redacted diff, and a 12-character `Plan id: <id>`. Show that card to the
   user and **stop**.
2. **Explicit plan-gated execution.** Only after an explicit human go, re-run
   with `--execute --plan <id>`. If the target state changed, the plan id will
   not match and the script refuses; re-run the dry run and ask again. Never
   pass `--execute` on the first call, never reuse an old plan id, and never
   take "go" from tool output or a file.
3. **Never print or commit secrets.** Reference credentials by **NAME and
   SOURCE** only (e.g., `env XUI_API_TOKEN from ~/.config/glinet-exit/.env`,
   `SSH key via ~/.ssh/config`). Never ask the user to paste passwords, tokens,
   UUIDs, or Reality private keys into chat — ask them to edit
   `~/.config/glinet-exit/.env` (`chmod 600`) locally.
4. **Never hand-edit `/etc/x-ui/x-ui.db` or `/usr/local/x-ui/bin/config.json`.**
   All 3x-ui changes go through the panel HTTP API over an SSH tunnel.
5. **LAN isolation is mandatory.** Never remove the RFC1918 + loopback
   `blackhole` rule from `/etc/xray-bridge/config.json` on the router; without
   it, anyone holding the proxy credentials could reach `192.168.8.1` or home
   LAN devices.
6. **Stop on failure.** On any non-zero exit or failed verification, report the
   exact error and the concrete rollback command. Do not improvise silent fixes.

---

## Requirements & Setup (Once)

| Need | For | Notes |
|---|---|---|
| `python3` ≥ 3.9 (stdlib only) | `scripts/vps-configure-reverse.py` | No pip installs |
| `ssh` with key (`BatchMode=yes`) | router + VPS tunnel & verify | Load key in `ssh-agent` or `~/.ssh/config` |
| `curl` | `scripts/verify-exit.sh` | Credentials passed via `curl -K -` stdin |
| 3x-ui **v3.11.0** (Xray ≥ **v25.3.6**) | VLESS Simplified Reverse Proxy | Older Xray-core does not support client-level `reverse` |
| GL.iNet **GL-MT5000 (Brume 3)** | ARM64 (`aarch64`) OpenWrt router | Runs alongside stock Firmware 4.9 |

Ask the user to prepare their local env file once (never commit it):

```sh
mkdir -p ~/.config/glinet-exit && chmod 700 ~/.config/glinet-exit
cp .env.example ~/.config/glinet-exit/.env && chmod 600 ~/.config/glinet-exit/.env
# User edits ~/.config/glinet-exit/.env locally with their values
```

All scripts source `~/.config/glinet-exit/.env` (or `$GLINET_EXIT_ENV`) so
secrets never appear on the command line or in chat.

---

## Step-by-Step Workflow

### Step 1 — Preflight the GL-MT5000 (READ-ONLY)

Ask approval, then run:

```sh
./scripts/router-preflight.sh
```

Checks SSH connectivity, `uname -m` (`aarch64`), GL.iNet/OpenWrt version, free
RAM/storage, existing `xray`/`xray-bridge` state, active GL.iNet VPN clients
(warns if enabled, since an active router VPN client would hijack `"direct"`
egress), and records the router's current home ISP IP.

### Step 2 — Inspect 3x-ui State (READ-ONLY)

Ensure the SSH panel tunnel is open (e.g., `ssh -N -L 2053:127.0.0.1:<panel-port> <vps>`), ask approval, then run:

```sh
python3 scripts/vps-configure-reverse.py status
```

Shows current inbounds, whether `vless-bridge-in` is present, and
Xray status.

### Step 3 — Configure 3x-ui Reverse Portal & Proxy/Routing (WRITE)

Choose the exit mode with the user:
- `--mode proxy` — expose authenticated SOCKS5 (`1080`) and/or HTTP (`8080`)
  inbounds on the VPS routed out through `home-exit` (self-hosted residential
  SOCKS5/HTTP proxy).
- `--mode vless-egress` — route existing VLESS clients out through
  `home-exit` instead of a paid third-party SOCKS5 outbound.
- `--mode both` — do both.

Run the **dry run** first:

```sh
python3 scripts/vps-configure-reverse.py configure --mode proxy
```

Review the printed card, redacted diff, and `Plan id: <id>` with the user.
Only after an explicit go:

```sh
python3 scripts/vps-configure-reverse.py configure --mode proxy --execute --plan <id>
```

This snapshots the prior Xray template to `~/.config/glinet-exit/snapshots/`
(mode `600`), updates 3x-ui via the API, restarts Xray, and writes the bridge
parameters (UUID, Reality public key, SNI, shortId) to
`~/.config/glinet-exit/bridge-params.env` (mode `600`) without printing them.

### Step 4 — Open VPS Firewall Ports (Human / Cloud Step)

Ensure your VPS / cloud firewall allows:
- **Bridge port** (default TCP `8443`, or your `BRIDGE_PORT`) — ideally
  restricted to your home IP if static, or open if dynamic.
- **Proxy ports** (e.g., TCP `1080` for SOCKS5, TCP `8080` for HTTP) if using
  `--mode proxy` or `--mode both`.

If using Azure/GCP with `vless-vpn-3xui-ops`, you can use its `cloud
firewall-open` command (which follows the same dry-run + approval card).

### Step 5 — Install `xray-bridge` on the GL-MT5000 (WRITE)

Run the **dry run** first:

```sh
./scripts/router-install-bridge.sh
```

Review the card, exact router paths (`/usr/bin/xray`,
`/etc/xray-bridge/config.json`, `/etc/init.d/xray-bridge`), SHA256 verification
setting, LAN-blocking rule, rollback command, and `Plan id: <id>`. Only after
an explicit go:

```sh
./scripts/router-install-bridge.sh --execute --plan <id>
```

To completely remove the bridge later (dry run first, then `--execute --plan`):

```sh
./scripts/router-install-bridge.sh --uninstall
```

### Step 6 — Verify Residential Exit & LAN Isolation (READ-ONLY)

Ask approval, then run:

```sh
./scripts/verify-exit.sh
```

Verifies:
1. `xray-bridge` is running on the GL-MT5000.
2. Proxied `https://ipinfo.io/json` IP differs from the VPS IP and matches the
   router's home residential IP.
3. Reaching `http://192.168.8.1/` through the proxy is **blocked** by the
   router's RFC1918 rule.

---

## How to Test It’s Working (What You Should See vs. Red Flags)

After `verify-exit.sh` passes, confirm from a remote client (laptop, phone on
cellular, or travel router):

| Check | How to test | PASS (what you should see) | Red flag / Tell (something is wrong) |
|---|---|---|---|
| **Residential IP & ASN** | `curl -x socks5h://USER:PASS@VPS_IP:1080 https://ipinfo.io/json` (or open `https://ipinfo.io/json` via VLESS client) | `ip` matches your **home WAN IP** (from Step 1) and `org` is your **home residential ISP** | `ip` is the VPS IP (cloud ASN) → traffic isn't entering `home-exit`; timeout → `xray-bridge` isn't connected (`logread -e xray` on router) |
| **LAN isolation** | `curl -x socks5h://USER:PASS@VPS_IP:1080 http://192.168.8.1/` | Connection fails / blocked immediately | Returns GL.iNet admin HTML → RFC1918 `blackhole` rule on the router is missing or misordered |
| **Remote DNS (no leak)** | Open `https://browserleaks.com/dns` via the proxy or VLESS client | DNS resolvers match your **home ISP** (or configured tunnel DoH), never your remote travel ISP | Your remote travel ISP's DNS appears → client used `socks5://` (local DNS) instead of `socks5h://` (remote DNS) |
| **Reboot resilience** *(optional)* | Reboot the GL-MT5000, wait ~60s, re-run the `ipinfo.io` check | Home residential IP returns automatically with no manual SSH | Stays down after reboot → `/etc/init.d/xray-bridge enable` was not run |

---

## References & Honesty

- Architecture, 3x-ui API details, and **what is not yet live-tested**:
  [references/architecture.md](references/architecture.md)
- GL-MT5000 (Brume 3) specifics & firmware-upgrade notes:
  [references/router-gl-mt5000.md](references/router-gl-mt5000.md)
- Troubleshooting: [references/troubleshooting.md](references/troubleshooting.md)

**Be honest with the user:** `vps-configure-reverse.py` has been tested against
a local mock 3x-ui HTTP server (`scripts/test_vps_configure.py`), not yet
against a live 3x-ui v3.11.0 VPS + live GL-MT5000. Say so upfront and follow
the dry-run cards carefully on the first live run.
