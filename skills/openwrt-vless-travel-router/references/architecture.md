# Architecture & Unverified Notes

## Why `sing-box` TUN + UCI Kill Switch

On OpenWrt 24.10+ / 25.12+ (including the Netis NX62 / Netcore N60 Pro with
MediaTek MT7986A ARM64), `sing-box` in **TUN mode** (`tun0`, `auto_route: true`,
`strict_route: true`) gives transparent TCP + UDP + DNS tunneling for every LAN
client without fragile manual `tproxy`/`nftables` rules.

### Kill Switch Design
- Every existing `lan -> wan` firewall forwarding rule is set to `enabled=0`.
- A dedicated `tun` firewall zone (`device=tun0`, `masq=1`, `mtu_fix=1`) is
  created with a single `lan -> tun` forwarding rule.
- Only traffic originating from the **router itself** (`sing-box` dialing the
  3x-ui VPS on TCP 443) can leave `wan`.
- If `sing-box` crashes or the VPS is unreachable, `tun0` disappears and LAN
  clients get **zero internet** rather than silently falling back to the local
  hotel/ISP WAN.

### Pairing With the Rest of the Stack
1. **3x-ui VPS:** [`vless-vpn-3xui-skill`](../../vless-vpn-3xui-skill/)
   provides the `vless://` Reality link (`xtls-rprx-vision`, uTLS `chrome`).
2. **Optional Home Residential Exit:**
   [`glinet-3xui-residential-exit`](../../glinet-3xui-residential-exit/)
   routes the 3x-ui VPS egress out through your own home GL-MT5000 residential
   ISP. Combined with this travel router, a work laptop plugged in via Ethernet
   sees only your home residential IP.
3. **Flashing OpenWrt First:**
   [`netis-nx62-openwrt-safe-flash`](../../netis-nx62-openwrt-safe-flash/)
   installs OpenWrt safely on a Netis NX62 / Netcore N60 Pro.

## Not Yet Verified (Be Explicit With the User)

- `render-singbox-config.py` has been verified with unit tests
  (`scripts/test_render_config.py`).
- `router-preflight.sh`, `router-apply-travel.sh`, and
  `verify-travel-router.sh` have been syntax-checked (`sh -n`) and written for
  BusyBox `ash` + OpenWrt UCI (`apk` and `opkg`), **not** yet executed
  end-to-end against a live OpenWrt router.
- Always stay plugged into a **wired LAN port** when applying firewall changes
  so you can run `--rollback` if anything behaves unexpectedly.
