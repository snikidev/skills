# GL.iNet GL-MT5000 (Brume 3) Notes

## Hardware & OS

- **CPU:** MediaTek MT7987A quad-core 2.0 GHz (`aarch64` / `arm64-v8a`)
- **RAM / Storage:** 1 GB DDR4 / 8 GB eMMC
- **Ports:** 3 × 2.5 Gbps Ethernet (1 WAN + 2 LAN), 1 × USB 3.0, USB-C 5V/3A (< 5W)
- **OS:** GL.iNet Firmware 4.9 (OpenWrt-based, BusyBox `ash`, `procd` init)

## Runs Alongside Stock Firmware

`router-install-bridge.sh` does **not** flash or replace GL.iNet firmware. It
adds only three paths:

- `/usr/bin/xray` — standalone ARM64 Xray-core binary (~25 MB)
- `/etc/xray-bridge/config.json` — bridge config (`chmod 600`)
- `/etc/init.d/xray-bridge` — OpenWrt `procd` service (`respawn` enabled)

Everything in the GL.iNet Web UI (`http://192.168.8.1`) keeps working normally.

## Avoiding VPN Client Conflicts

Do **not** leave a router-wide WireGuard or OpenVPN client enabled on the
GL-MT5000 unless you exclude router-originated traffic. Otherwise the bridge's
`"direct"` outbound will exit through that VPN instead of your residential ISP.
`router-preflight.sh` checks for active `wgclient` / `ovpnclient` interfaces.

## Firmware Upgrades

When upgrading GL.iNet firmware:
- `/usr/bin/xray` may be wiped by `sysupgrade`.
- Keep your local `~/.config/glinet-exit/bridge-params.env` backup on your
  workstation; re-running `router-install-bridge.sh` restores the bridge cleanly
  in under a minute.
- Optional: add `/etc/xray-bridge/` and `/etc/init.d/xray-bridge` to
  `/etc/sysupgrade.conf` on the router if you choose "Keep Settings" on upgrade.

## LAN Isolation

`/etc/xray-bridge/config.json` always includes a `blackhole` rule blocking
`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, and `127.0.0.0/8` for traffic
arriving on `inboundTag: ["from-vps"]`. This ensures remote proxy users cannot
reach the GL-MT5000 admin panel (`192.168.8.1`), your upstream home router
(`192.168.68.1`), or any home LAN device.

## Wired LAN Requirement & Remote Management While Away

- **Wired LAN during setup:** GL.iNet blocks SSH on its WAN interface by
  default. Your workstation must be connected to one of the GL-MT5000’s
  **wired LAN ports (`192.168.8.1`)** (with any local workstation VPN paused)
  whenever installing or editing `/etc/xray-bridge/config.json` — **unless**
  you enable Tailscale below. Once configured, unplug your workstation and
  leave the GL-MT5000 running headless 24/7.
- **Remote SSH via Tailscale (recommended before traveling):** Enable
  **Applications → Tailscale** in the GL.iNet Web UI (free Personal plan, no
  GB cap), and click **Disable key expiry** for the GL-MT5000 in
  `login.tailscale.com/admin/machines`. You can then SSH from anywhere via
  `ssh -i ~/.ssh/id_glmt5000 root@<100.x.y.z>` if you ever need to point the
  bridge at a new VPS while away.
- **Zero-touch VPS swaps via DNS:** Optionally point a low-TTL, DNS-only `A`
  record (e.g. `res-bridge.example.com`) at your VPS IP and use that hostname
  in `outbounds[].settings.address`. Swapping VPSes while away then only
  requires reusing the saved bridge UUID/Reality keys and updating the DNS `A`
  record.

## Serving Multiple 3x-ui VPSes From One GL-MT5000

A single GL-MT5000 can maintain multiple simultaneous reverse tunnels (e.g.,
`from-vps` and `from-vps-res`) by adding additional `vless` outbounds in
`/etc/xray-bridge/config.json` and including every reverse tag in **both** the
RFC1918 `blackhole` rule and the `direct` exit rule.
