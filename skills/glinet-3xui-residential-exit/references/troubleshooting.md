# Troubleshooting

## 1. Proxy Connects, But `ipinfo.io` Shows the VPS IP
- Check `python3 scripts/vps-configure-reverse.py status`: confirm
  `vless-bridge-in` is present and the routing rule maps your `inboundTag`
  (e.g. `inbound-1080`) to `home-exit`.
- On the router, check logs: `ssh root@192.168.8.1 'logread -e xray | tail -n 40'`.
  If the bridge is not connected, Xray on the VPS may fall back or time out.

## 2. Xray Rejects `"reverse"` Key on Startup
- Your 3x-ui VPS or router is running an Xray-core older than **v25.3.6**.
- Update Xray-core in 3x-ui (pinned v3.11.0 ships Xray v26.10.21) and check
  `/usr/bin/xray version` on the GL-MT5000.

## 3. Bridge Can't Reach VPS (`ERR_TIMED_OUT` / Connection Refused)
- Verify TCP `BRIDGE_PORT` (default `8443`) is open in your cloud firewall
  (Azure NSG / GCP VPC firewall) and host firewall (`ufw status`).
- From the router, test TCP reachability:
  `nc -zv YOUR_VPS_IP 8443`.
- Verify `REALITY_PUBLIC_KEY`, `BRIDGE_UUID`, `BRIDGE_SHORT_ID`, and
  `REALITY_SNI` in `/etc/xray-bridge/config.json` match the VPS.

## 4. `verify-exit.sh` Reports Home IP Differs From Router WAN IP
- Check if a WireGuard/OpenVPN client is active in GL.iNet UI → **VPN**.
- Check if your home ISP uses carrier-grade NAT (CGNAT) with a rotating pool
  of exit IPs (in which case the ISP ASN/org will still match your home ISP,
  not the VPS datacentre).

## 5. DNS Leaks to VPS or Local ISP
- Always use `socks5h://` (remote DNS) instead of `socks5://` in `curl` and
  proxy clients so DNS lookups travel through the tunnel and resolve on the
  GL-MT5000's home ISP.
