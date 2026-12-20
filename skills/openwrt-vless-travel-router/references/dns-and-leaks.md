# DNS Hardening & Leak Defense

## What the Optional Geo-DNS Layer Blocks

When `BLOCK_GEO_DNS=1` (default), `router-apply-travel.sh` writes
`/etc/dnsmasq.d/99-travel-geo-block.conf` returning `NXDOMAIN` for dedicated OS
geolocation lookup hosts:

- `gs-loc.apple.com`, `ls.apple.com`, `gsp-ssl.ls.apple.com`, `gsp64-ssl.ls.apple.com` (Apple Location Services)
- `location.services.mozilla.com` (Mozilla Location Service)
- `inference.location.live.net` (Microsoft Windows Location Service)

It intentionally does **not** block `www.googleapis.com` because doing so breaks
Google Workspace, Chrome updates, and other normal services.

## Defense-in-Depth Only

Blocking geolocation domains at the router DNS layer is helpful, **not** a
complete replacement for client hygiene:
- If a laptop’s **Wi-Fi radio is on**, the OS or an MDM agent can still scan
  nearby Wi-Fi BSSIDs locally (or query Google’s geolocation endpoint over
  `googleapis.com`).
- **Always connect the laptop via Ethernet and turn Wi-Fi OFF** on the laptop.
- Disable **Automatic Time Zone** and **Location Services** in OS settings.
- Keep any **2FA authenticator phone** in Airplane Mode + connected to the
  travel router’s Wi-Fi, or use a hardware security key / offline TOTP.

## DNS Bypass Prevention
- `sing-box` intercepts DNS via `tun0` and resolves over DoH
  (`https://1.1.1.1/dns-query` by default) **through `vless-out`**.
- The firewall also rejects outbound LAN port `853` (DNS-over-TLS) so clients
  cannot silently bypass router DNS.
- IPv6 is disabled on `wan`, `wan6`, and LAN RA/DHCPv6 to prevent local ISP
  IPv6 leaks.
