# openwrt-vless-travel-router

Configure an OpenWrt router (e.g. a **Netis NX62 / Netcore N60 Pro** flashed
with [netis-nx62-openwrt-safe-flash](../netis-nx62-openwrt-safe-flash/)) as a
zero-leak **VLESS Reality** travel router that routes all LAN devices through
your **3x-ui** server (and optionally out through your home residential exit
via [glinet-3xui-residential-exit](../glinet-3xui-residential-exit/)).

## What It Ships

- `SKILL.md` — strict human-approval Card Protocol workflow (dry-run + plan-id
  on every write, UCI backup & rollback, zero secrets in chat or git).
- `.env.example` — template for `~/.config/openwrt-travel/.env` (`chmod 600`).
- `scripts/router-preflight.sh` — read-only preflight on OpenWrt (version,
  `apk`/`opkg`, arch, RAM/storage, `sing-box` & `kmod-tun` availability, WAN IP).
- `scripts/render-singbox-config.py` — stdlib Python builder that parses a
  `vless://` Reality URL (or explicit fields) and emits a `sing-box` TUN config
  with `--redact` support for safe review.
- `scripts/router-apply-travel.sh` — POSIX `sh` / BusyBox `ash` configurator
  (dry-run + plan-id by default, `--rollback` to restore UCI backups): installs
  `sing-box` + `kmod-tun`, enforces a `LAN -> tun0` kill switch, disables IPv6,
  blocks LAN DNS bypass (53/853), and configures an optional `dnsmasq`
  geolocation-domain blocklist.
- `scripts/verify-travel-router.sh` — read-only verification of `sing-box`,
  `tun0`, kill switch, IPv6 state, geo-DNS blocking, and egress IP.
- `scripts/test_render_config.py` — stdlib unit tests for `render-singbox-config.py`.
- `references/` — architecture & unverified notes, DNS/leak defense guide, and
  troubleshooting.

## License

MIT © snikidev
