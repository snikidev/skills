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
