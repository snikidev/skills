# Architecture & Unverified Notes

## Why VLESS Simplified Reverse Proxy

Most home internet connections sit behind a home router NAT (e.g. `192.168.68.1`)
and often ISP CGNAT, with dynamic IPv4 addresses and no port forwarding.

Starting in **Xray-core v25.3.6**, Xray added **VLESS Simplified Reverse Proxy**
(replacing the deprecated top-level `"reverse": { "portals": [...], "bridges": [...] }`
syntax):

1. **VPS / Portal (3x-ui):** A dedicated VLESS+Reality inbound (`vless-bridge-in`)
   contains a single dedicated UUID with `"reverse": { "tag": "home-exit" }`.
   That tag becomes a virtual outbound inside Xray's router.
2. **Home Router / Bridge (GL-MT5000):** Xray runs a VLESS+Reality outbound
   dialing the VPS with `"reverse": { "tag": "from-vps" }`. That tag becomes a
   virtual inbound on the router.
3. **Routing on VPS:** Any `inboundTag` routed to `"home-exit"` — whether
   authenticated SOCKS5 (`inbound-1080`), HTTP (`inbound-8080`), or your
   existing VLESS-Reality-443 VPN inbound from `vless-vpn-3xui-skill` — is
   multiplexed down the reverse tunnel to the GL-MT5000.
4. **Routing on GL-MT5000:** Traffic arriving on `"from-vps"` is first checked
   against an RFC1918 + loopback `blackhole` rule (`10/8`, `172.16/12`,
   `192.168/16`, `127/8`) so remote clients cannot access your home LAN or
   `192.168.8.1`, and everything else exits via `"direct"` (`freedom` with
   `domainStrategy: "UseIP"` so DNS resolves locally via your home ISP).

## Replacing a Paid ISP Proxy in `vless-vpn-3xui-skill`

`vless-vpn-3xui-skill` optionally routes VLESS-Reality-443 clients out through
a paid static ISP SOCKS5 outbound. Running:

```sh
python3 scripts/vps-configure-reverse.py configure --mode vless-egress
```

routes your enabled VLESS panel inbound(s) to `"home-exit"` instead of a paid
third-party proxy (while preserving 3x-ui's `api -> api`, `geoip:private`, and
`bittorrent -> blocked` rules). Use `--mode both` if you also want direct
`host:port:user:pass` SOCKS5/HTTP endpoints on the VPS.

## Sources

- XTLS/Xray-core VLESS Simplified Reverse Proxy documentation (v25.3.6+)
- MHSanaei/3x-ui v3.11.0 API endpoints (vendored from `vless-vpn-3xui-skill/scripts/xui_api.py`)
- GL.iNet GL-MT5000 (Brume 3) hardware specs & Firmware 4.9 release notes

## Verification Status

- **Live-tested end-to-end (`--mode vless-egress`):** Verified on a real
  **GL.iNet GL-MT5000 (Brume 3, Firmware 4.9.2, Xray 26.2.6 ARM64)** running
  dual simultaneous reverse bridges to **both**:
  - **3x-ui `v2.9.4` (Xray `26.4.25`)** Docker on Azure, and
  - **3x-ui `v3.12.0` (Xray `26.11.9`)** Docker Compose v2 on Azure.
  Confirmed `ESTABLISHED` bridge sockets on the router, `tcp:v1.rvs.cool:0` /
  `udp:reverse:0` registration in 3x-ui logs, custom `xraySetting.inbounds`
  preservation across Xray restarts, and home residential IP egress from remote
  VLESS clients.
- **Mock-tested only:** `--mode proxy` (SOCKS5/HTTP inbounds), `--mode both`,
  `rollback`, and `3x-ui v3.x` Bearer token auth are verified via
  `scripts/test_vps_configure.py` against a local mock panel.
- **Recommended panel version for new VPS builds:** **3x-ui v3.x (`v3.11.0+` /
  `v3.12.0`)** — gives scoped API Bearer tokens, Xray v26.x out of the box,
  and modern Docker Compose v2 or systemd support without legacy
  `docker-compose 1.29.2` bugs.
