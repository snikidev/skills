# glinet-3xui-residential-exit

Turn a **GL.iNet GL-MT5000 (Brume 3)** (or another ARM64 OpenWrt/GL.iNet
router) behind home NAT/CGNAT into a private residential exit node for a
**3x-ui** VPS using **Xray VLESS Simplified Reverse Proxy** — replacing paid
residential / static ISP proxies with your own home IP.

## What It Ships

- `SKILL.md` — strict human-approval workflow using the Card Protocol (dry-run
  + plan-id gate on every write, zero secrets in chat or git).
- `.env.example` — template for `~/.config/glinet-exit/.env` (`chmod 600`).
- `scripts/router-preflight.sh` — read-only preflight on the GL-MT5000 (CPU
  arch, firmware, storage/RAM, active VPN client warning, home WAN IP).
- `scripts/vps-configure-reverse.py` — stdlib Python CLI talking to the 3x-ui
  HTTP API over an SSH tunnel (status, dry-run/plan-id configure, snapshot
  backup, rollback).
- `scripts/router-install-bridge.sh` — POSIX `sh` / BusyBox `ash` installer
  and uninstaller for `xray-bridge` on the GL-MT5000 (dry-run + plan-id by
  default, optional SHA256 pin, RFC1918 LAN-blocking rule).
- `scripts/verify-exit.sh` — read-only end-to-end check (bridge status,
  residential IP vs VPS IP, and LAN isolation check via `curl -K -`).
- `scripts/test_vps_configure.py` — stdlib mock-panel test suite for
  `vps-configure-reverse.py`.
- `references/` — architecture & unverified notes, GL-MT5000 hardware/OS guide,
  and troubleshooting.

## Quick Start

```sh
mkdir -p ~/.config/glinet-exit && chmod 700 ~/.config/glinet-exit
cp .env.example ~/.config/glinet-exit/.env && chmod 600 ~/.config/glinet-exit/.env
# Fill in ~/.config/glinet-exit/.env locally, then run the dry-run steps from SKILL.md
```

## Credits & References

- [XTLS/Xray-core](https://github.com/XTLS/Xray-core) (VLESS Simplified Reverse Proxy, v25.3.6+)
- [MHSanaei/3x-ui](https://github.com/MHSanaei/3x-ui) (panel HTTP API, pinned v3.11.0)
- Companion skills in this repo: [`vless-vpn-3xui-skill`](../vless-vpn-3xui-skill/)
  (`xui_api.py` vendored in `scripts/_vendor/`) and [`vless-vpn-3xui-ops`](../vless-vpn-3xui-ops/)
  (Card Protocol & plan-id pattern).

## License

MIT © snikidev
