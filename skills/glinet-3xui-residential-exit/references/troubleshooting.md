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

## 6. `app/dispatcher: non existing outTag: home-exit` in 3x-ui Logs
- This means the GL-MT5000 bridge is **not** connected yet (Xray registers
  `home-exit` dynamically when the bridge connects with the reverse UUID).
- On the GL-MT5000, run `netstat -tn | grep <VPS_IP>` — you must see an
  `ESTABLISHED` connection to `<VPS_IP>:<BRIDGE_PORT>`.
- In `3xui_app` logs, a live bridge prints:
  `received request for tcp:v1.rvs.cool:0` and `dispatching request to udp:reverse:0`.
- Double-check `/etc/xray-bridge/config.json`: `"reverse": {"tag": "from-vps"}`
  **must be inside `outbounds[0].settings`** (alongside `address`, `port`, `id`,
  `flow`, `encryption`), not at the top level of the outbound object.

## 7. Legacy Docker 3x-ui (`v2.9.4`) Gotchas
- **Port mapping:** Any new `BRIDGE_PORT` (e.g. `8444`) must be added to both
  your cloud firewall **and** `docker-compose.yml` (`ports:`).
- **`docker-compose 1.29.2` `KeyError: 'ContainerConfig'`:** Legacy compose
  crashes when recreating an existing container in-place on modern Docker
  Engine. Remove the stopped container first (`sudo docker rm <old_name>` —
  host bind mounts are untouched) and then run `sudo docker-compose up -d`.
- **HTTPS drops to HTTP after container restart:** If logs show
  `open /public.key: no such file or directory`, point 3x-ui permanently at the
  mounted `/root/cert/` files:
  `sudo docker exec 3xui_app /app/x-ui cert -webCert /root/cert/public.key -webCertKey /root/cert/private.key && sudo docker restart 3xui_app`.
- **Self-signed panel cert:** Set `PANEL_INSECURE_TLS=1` in `~/.config/glinet-exit/.env`.
- **Password with `$` in `.env`:** Single-quote it (`XUI_PASSWORD='...'`) so
  POSIX `sh` (`set -u`) does not treat `$foo` as an unbound variable.

## 8. GL.iNet SSH Key Setup (Dropbear)
- GL.iNet/OpenWrt runs Dropbear SSH, which reads `/etc/dropbear/authorized_keys`
  (not `~/.ssh/authorized_keys`). Authorize your public key once with:
  `cat ~/.ssh/id_glmt5000.pub | ssh root@192.168.8.1 'cat >> /etc/dropbear/authorized_keys && chmod 600 /etc/dropbear/authorized_keys'`.
