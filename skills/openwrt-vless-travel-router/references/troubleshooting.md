# Troubleshooting

## 1. No Internet on LAN Clients After Apply
- SSH into `root@192.168.1.1` (wired LAN always stays reachable) and check:
  ```sh
  logread -e sing-box | tail -n 40
  ip link show tun0
  ```
- If `sing-box` failed to start, the **kill switch is working as intended**
  (blocking LAN fallback to WAN). Verify `VLESS_URL` / Reality keys / SNI in
  `~/.config/openwrt-travel/.env`, or run `./scripts/router-apply-travel.sh --rollback`.

## 2. `sing-box` Package Not Found in Feeds
- Check OpenWrt version (`cat /etc/openwrt_release`). OpenWrt 24.10+ and 25.12+
  include `sing-box` in standard package feeds (`opkg` on 24.10, `apk` on 25.12+).
- Ensure the router has working WAN internet *before* running
  `router-apply-travel.sh` so `apk add` / `opkg install` can fetch packages.

## 3. Hotel Captive Portal Blocks Initial Login
- Captive portals require temporary direct WAN access before the VPS tunnel
  can connect.
- Temporarily authenticate the hotel portal from a personal phone (and clone
  its MAC on the travel router WAN if needed), or run `--rollback`, log into
  the portal, and re-apply.

## 4. Corporate VPN-over-VPN Drops Packets or Stalls
- Nested tunnels reduce effective MTU. `render-singbox-config.py` sets
  `tun0` MTU to `1400` and enables `mtu_fix=1` on the `tun` firewall zone.
  If a corporate VPN still stalls on large TLS handshakes, try lowering `mtu`
  to `1280` in `/etc/sing-box/config.json` and restarting `sing-box`.
