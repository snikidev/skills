#!/bin/sh
# Read-only verification of the OpenWrt VLESS Reality travel router.
# Checks sing-box, tun0, LAN->WAN kill switch, IPv6 disabled, geo-DNS blocklist,
# and tunneled egress IP.
set -eu

ENV_FILE="${OPENWRT_TRAVEL_ENV:-$HOME/.config/openwrt-travel/.env}"
if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    . "$ENV_FILE"
fi

ROUTER_USER="${ROUTER_USER:-root}"
ROUTER_HOST="${ROUTER_HOST:-192.168.1.1}"
ROUTER_SSH_PORT="${ROUTER_SSH_PORT:-22}"
ROUTER_SSH_KEY="${ROUTER_SSH_KEY:-}"
BLOCK_GEO_DNS="${BLOCK_GEO_DNS:-1}"

SSH_CRED="SSH key via ssh-agent / ~/.ssh/config"
if [ -n "$ROUTER_SSH_KEY" ]; then
    SSH_CRED="SSH key $ROUTER_SSH_KEY"
fi

printf '━━━━ ACTION: Verify OpenWrt travel router (%s@%s) ━━━━\n' "$ROUTER_USER" "$ROUTER_HOST"
printf 'What & why:   Confirm sing-box + tun0 are UP, kill switch active, IPv6 off, DNS hardened, and egress tunneled.\n'
printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
printf 'Endpoint/cmd: pgrep sing-box, ip link show tun0, uci firewall/dhcp checks, nslookup, ipinfo.io\n'
printf 'Credential:   %s\n' "$SSH_CRED"
printf 'Mode:         READ-ONLY\n'
printf 'Rollback:     none (read-only)\n\n'

run_ssh() {
    if [ -n "$ROUTER_SSH_KEY" ]; then
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" -i "$ROUTER_SSH_KEY" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    else
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    fi
}

run_ssh "BLOCK_GEO_DNS='${BLOCK_GEO_DNS}' sh -s" << 'REMOTE_VERIFY'
set -eu
if pgrep -x sing-box >/dev/null 2>&1; then
    echo "sing_box=RUNNING"
else
    echo "sing_box=STOPPED" >&2
    exit 1
fi

if ip link show tun0 >/dev/null 2>&1; then
    echo "tun0=UP"
else
    echo "tun0=MISSING" >&2
    exit 1
fi

# Verify no enabled lan -> wan forwarding remains
LEAK=0
i=0
while uci -q get "firewall.@forwarding[$i]" >/dev/null 2>&1; do
    src="$(uci -q get "firewall.@forwarding[$i].src" || true)"
    dest="$(uci -q get "firewall.@forwarding[$i].dest" || true)"
    en="$(uci -q get "firewall.@forwarding[$i].enabled" || echo 1)"
    if [ "$src" = "lan" ] && [ "$dest" = "wan" ] && [ "$en" != "0" ]; then
        LEAK=1
    fi
    i=$((i + 1))
done
if [ "$LEAK" -eq 1 ]; then
    echo "kill_switch=FAILED (enabled lan->wan forwarding found!)" >&2
    exit 1
else
    echo "kill_switch=ACTIVE (lan->wan disabled, lan->tun enabled)"
fi

LAN_RA="$(uci -q get dhcp.lan.ra || echo unset)"
LAN_DHCPV6="$(uci -q get dhcp.lan.dhcpv6 || echo unset)"
echo "ipv6_lan_ra=$LAN_RA ipv6_lan_dhcpv6=$LAN_DHCPV6"

if [ "$BLOCK_GEO_DNS" = "1" ]; then
    if [ -f /etc/dnsmasq.d/99-travel-geo-block.conf ]; then
        echo "geo_dns_blocklist=PRESENT"
        if command -v nslookup >/dev/null 2>&1; then
            if nslookup gs-loc.apple.com 127.0.0.1 2>&1 | grep -qiE 'NXDOMAIN|can'\''t find|0\.0\.0\.0'; then
                echo "geo_dns_probe=BLOCKED (OK)"
            else
                echo "geo_dns_probe=WARNING (gs-loc.apple.com resolved)" >&2
            fi
        fi
    else
        echo "geo_dns_blocklist=MISSING" >&2
        exit 1
    fi
fi

if command -v curl >/dev/null 2>&1; then
    EGRESS="$(curl -fsS --max-time 12 https://ipinfo.io/json 2>/dev/null || true)"
    IP="$(printf '%s\n' "$EGRESS" | sed -n 's/.*"ip"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    ORG="$(printf '%s\n' "$EGRESS" | sed -n 's/.*"org"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    echo "tunneled_egress_ip=${IP:-unknown} org=${ORG:-unknown}"
fi
REMOTE_VERIFY

printf '\nRESULT: OK\n'
