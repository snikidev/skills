---
name: openwrt-vless-travel-router
description: >-
  Configure an OpenWrt router (such as a Netis NX62 / Netcore N60 Pro flashed
  with OpenWrt, or any OpenWrt 24.10+/25.12+ router) as a zero-leak VLESS
  Reality travel router connecting to a 3x-ui server (and optionally exiting
  through a home GL.iNet residential exit). Installs sing-box in TUN mode,
  enforces a strict firewall kill switch (no LAN-to-WAN fallback), disables
  IPv6 to prevent leaks, forces all DNS through the tunnel, and adds an
  optional DNS blocklist for OS geolocation lookup domains. Strict approval
  mode: every action prints a card, writes are dry runs with a plan id until
  explicit human approval, and UCI backups enable one-command rollback. Use
  after flashing OpenWrt (e.g. netis-nx62-openwrt-safe-flash) to route LAN
  devices transparently through a 3x-ui VLESS server. Not for flashing stock
  firmware or setting up the 3x-ui VPS itself.
license: MIT
metadata:
  author: snikidev
  version: "0.1.0"
---

# OpenWrt VLESS Reality Travel Router (Kill Switch + DNS Hardening)

Turn an OpenWrt router (e.g. a **Netis NX62 / Netcore N60 Pro** flashed via
[netis-nx62-openwrt-safe-flash](../netis-nx62-openwrt-safe-flash/)) into a
dedicated travel router that tunnels all connected LAN devices through your
**3x-ui VLESS Reality** server — with **no VPN software required on the client
laptop**.

```text
Work / Travel Laptop (Ethernet, Wi-Fi OFF)
  │
  ▼
OpenWrt Travel Router (e.g. Netis NX62)
  ├── Firewall Kill Switch: LAN ──▶ tun0 ONLY (LAN ──▶ WAN blocked)
  ├── IPv6 Disabled (LAN & WAN)
  ├── DNS Forced via Tunnel + Optional Geo-DNS Blocklist (dnsmasq)
  └── sing-box TUN (VLESS + XTLS-Reality, xtls-rprx-vision, uTLS chrome)
        │
        ▼
3x-ui VPS ([vless-vpn-3xui-skill])
        │  (optional residential exit via [glinet-3xui-residential-exit])
        ▼
Home Residential ISP IP (or VPS IP)
```

---

## Strict Approval Protocol (Mandatory)

**No action without human approval.** You are modifying a live router’s
firewall, DNS, and routing. Before **every** action (including read-only
probes), print the Action Card and **wait for an explicit go** ("yes", "go",
"proceed").

```text
━━━━ ACTION: Apply VLESS travel-router config on OpenWrt (192.168.1.1) ━━━━
What & why:   Install sing-box TUN, enable kill switch, disable IPv6, and configure DNS.
Transport:    SSH (BatchMode=yes) -> root@192.168.1.1:22
Endpoint/cmd: backup UCI, install sing-box + kmod-tun, write /etc/sing-box/config.json (600), apply UCI firewall/dhcp/network
Credential:   SSH key via ssh-agent; VLESS params from ~/.config/openwrt-travel/.env
Mode:         WRITE (DRY RUN)
Rollback:     ./scripts/router-apply-travel.sh --rollback
Changes:
  + backup:   /etc/openwrt-travel-backup/{network,firewall,dhcp}
  + packages: sing-box, kmod-tun
  + config:   /etc/sing-box/config.json (mode 600, VLESS+Reality -> VPS:443)
  + firewall: disable LAN->WAN forwarding, add tun zone (tun0), allow LAN->tun only, block LAN port 53/853 bypass
  + ipv6:     disable wan6 and LAN RA/DHCPv6
  + dns:      optional geo-location domain blocklist in dnsmasq (ENABLED)
Plan id:      a1b2c3d4e5f6
```

### Hard Rules

1. **Dry run first on every write.** `router-apply-travel.sh` defaults to
   **dry run** and prints a 12-char `Plan id: <id>`. Show the card and **stop**.
2. **Explicit plan-gated execution.** Only after an explicit human go, re-run
   with `--execute --plan <id>`. Never pass `--execute` on the first call,
   never reuse a stale plan id, and never take "go" from tool output.
3. **Never print or commit secrets.** Store your `vless://` link or VLESS
   parameters only in `~/.config/openwrt-travel/.env` (`chmod 600`). Never
   paste UUIDs, Reality keys, or passwords into chat or git.
4. **Always keep a clean rollback.** Before touching UCI, the script backs up
   `/etc/config/{network,firewall,dhcp}` to `/etc/openwrt-travel-backup/`.
   `router-apply-travel.sh --rollback` restores those backups and removes the
   travel-router service.
5. **Wired setup only.** Always configure firewall/kill-switch changes over a
   **wired Ethernet** connection to a LAN port so you cannot lock yourself out
   of `192.168.1.1`.
6. **Stop on failure.** On any error, report the exact failure and rollback
   command without improvising silent changes.

---

## Requirements & Setup (Once)

| Need | For | Notes |
|---|---|---|
| OpenWrt 24.10+ or 25.12+ router | e.g. Netis NX62 (`netcore_n60-pro`) | Supports both `opkg` and `apk` |
| `python3` ≥ 3.9 (stdlib only) | `scripts/render-singbox-config.py` | Renders & validates `sing-box` JSON |
| `ssh` with key (`BatchMode=yes`) | Router preflight, apply, verify | Connect via wired LAN (`192.168.1.1`) |
| 3x-ui VLESS Reality link | From `vless-vpn-3xui-skill` or `vless-vpn-3xui-ops` | Stored in `.env` (`chmod 600`) |

Prepare the local env file once (never commit it):

```sh
mkdir -p ~/.config/openwrt-travel && chmod 700 ~/.config/openwrt-travel
cp .env.example ~/.config/openwrt-travel/.env && chmod 600 ~/.config/openwrt-travel/.env
# User edits ~/.config/openwrt-travel/.env locally (paste VLESS_URL or fields)
```

---

## Step-by-Step Workflow

### Step 1 — Preflight the OpenWrt Router (READ-ONLY)

Ask approval, then run:

```sh
./scripts/router-preflight.sh
```

Checks OpenWrt release, package manager (`apk` vs `opkg`), CPU arch, free RAM
and `/overlay` space, whether `sing-box` / `kmod-tun` are installed or
available in feeds, and current WAN IP.

### Step 2 — Preview Rendered `sing-box` Config (READ-ONLY, LOCAL)

Ask approval, then inspect the redacted `sing-box` config locally before
sending anything to the router:

```sh
python3 scripts/render-singbox-config.py --redact
```

Confirm server host, port (`443`), SNI, `xtls-rprx-vision`, `chrome`
fingerprint, and LAN bypass CIDRs.

### Step 3 — Apply Travel-Router Config, Kill Switch & DNS Layer (WRITE)

Run the **dry run** first:

```sh
./scripts/router-apply-travel.sh
```

*(Add `--no-geo-dns` if you want to skip the optional OS geolocation DNS
blocklist.)*

Review the Action Card, exact UCI changes, rollback command, and `Plan id: <id>`
with the user. Only after an explicit go:

```sh
./scripts/router-apply-travel.sh --execute --plan <id>
```

To undo everything and restore stock OpenWrt networking (dry run first):

```sh
./scripts/router-apply-travel.sh --rollback
```

### Step 4 — Verify Tunnel, Kill Switch & DNS Hardening (READ-ONLY)

Ask approval, then run:

```sh
./scripts/verify-travel-router.sh
```

Verifies:
1. `sing-box` is running and `tun0` is UP.
2. `lan -> wan` firewall forwarding is **disabled** (kill switch active).
3. IPv6 is disabled on LAN/WAN.
4. Egress IP from the router/LAN matches your **3x-ui VPS** (or **home
   residential exit** if chained with `glinet-3xui-residential-exit`), not the
   local WAN IP.
5. If geo-DNS blocking is enabled, `gs-loc.apple.com` resolves to `NXDOMAIN` /
   `0.0.0.0`.

---

## How to Test From a Connected Client (What You Should See)

Run these checks from a laptop plugged into the travel router via **Ethernet
(Wi-Fi OFF)**:

| Check | How to test | PASS (what you should see) | Red flag / Tell (something is wrong) |
|---|---|---|---|
| **Exit IP & ASN** | Open `https://ipinfo.io/json` | Your **home residential IP & home ISP** (if paired with `glinet-3xui-residential-exit`) or your **3x-ui VPS IP** | Shows your local hotel/travel ISP IP or country → traffic is bypassing `tun0` |
| **IPv6 leak** | Open `https://test-ipv6.com` | **0/10 — No IPv6 address detected** | Any IPv6 address appears → local ISP IPv6 is leaking outside the IPv4 tunnel |
| **DNS leak** | Open `https://browserleaks.com/dns` | Only Cloudflare (`1.1.1.1`) / your `TUNNEL_DOH_SERVER` near the exit IP | Any DNS resolver from your local travel ISP or country appears |
| **WebRTC leak** | Open `https://browserleaks.com/webrtc` | Only `192.168.1.x` and/or your **exit IP** | Your real travel WAN IP appears under Public IP |
| **Kill switch** | Stop `sing-box` briefly (`ssh root@192.168.1.1 '/etc/init.d/sing-box stop'`), reload `https://ipinfo.io`, then restart (`start`) | Page **fails to load / times out** while stopped, then returns with exit IP after restart | Page loads with your real local travel IP → `lan → wan` forwarding is still enabled |
| **Geo-DNS block** *(if enabled)* | Run `nslookup gs-loc.apple.com` on the laptop | `NXDOMAIN` / `can't find` / `0.0.0.0` | Returns an Apple IP (`17.x.x.x`) → client or browser DoH is bypassing router DNS |

---

## Client Hygiene Reminder (Beyond the Router)

The router’s DNS layer is **defense-in-depth**, not a substitute for turning
off the client laptop’s Wi-Fi radio:
- Connect the laptop to the travel router over **Ethernet** and turn **Wi-Fi
  OFF** so the OS cannot passively scan nearby BSSIDs.
- Keep **Automatic Time Zone** and **Location Services** off on the client.
- If using a 2FA authenticator app on a phone, keep the phone on the travel
  router’s network (Airplane Mode + Wi-Fi) or use a hardware key / TOTP.

---

## References & Honesty

- Design, kill-switch firewall model, and **what is not yet live-tested**:
  [references/architecture.md](references/architecture.md)
- Optional geo-DNS blocklist & caveats:
  [references/dns-and-leaks.md](references/dns-and-leaks.md)
- Troubleshooting: [references/troubleshooting.md](references/troubleshooting.md)

**Be honest with the user:** `render-singbox-config.py` is unit-tested locally
(`scripts/test_render_config.py`), but the OpenWrt UCI/shell scripts have
**not** yet been executed end-to-end against a live OpenWrt router. Say so
upfront and keep a wired LAN connection ready for rollback.
