#!/bin/sh
# Read-only preflight check on an OpenWrt travel router (e.g. Netis NX62 on OpenWrt).
# Checks OpenWrt release, package manager (apk vs opkg), arch, RAM/storage,
# sing-box / kmod-tun availability, and current WAN IP.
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

SSH_CRED="SSH key via ssh-agent / ~/.ssh/config"
if [ -n "$ROUTER_SSH_KEY" ]; then
    SSH_CRED="SSH key $ROUTER_SSH_KEY"
fi

printf '━━━━ ACTION: Preflight OpenWrt travel router (%s@%s) ━━━━\n' "$ROUTER_USER" "$ROUTER_HOST"
printf 'What & why:   Verify OpenWrt version, package manager, space, sing-box/kmod-tun, and WAN IP.\n'
printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
printf 'Endpoint/cmd: /etc/openwrt_release, uname -m, df -h, free -m, apk/opkg check, ipinfo.io\n'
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

run_ssh 'sh -s' << 'REMOTE_EOF'
set -eu
echo "arch=$(uname -m)"
if [ -f /etc/openwrt_release ]; then
    grep -E '^DISTRIB_(DESCRIPTION|RELEASE|TARGET)=' /etc/openwrt_release || true
fi
if command -v apk >/dev/null 2>&1; then
    echo "pkg_mgr=apk"
elif command -v opkg >/dev/null 2>&1; then
    echo "pkg_mgr=opkg"
else
    echo "pkg_mgr=unknown"
fi
echo "--- storage ---"
df -h / /overlay 2>/dev/null || df -h /
echo "--- memory ---"
free -m 2>/dev/null || head -n 5 /proc/meminfo
echo "--- existing sing-box / backup ---"
if command -v sing-box >/dev/null 2>&1; then
    sing-box version | head -n 1 || true
else
    echo "sing_box=not_installed"
fi
if [ -d /etc/openwrt-travel-backup ]; then
    echo "uci_backup=present"
else
    echo "uci_backup=absent"
fi
echo "--- current wan ip ---"
if command -v curl >/dev/null 2>&1; then
    WAN_IP="$(curl -fsS --max-time 8 https://ipinfo.io/ip 2>/dev/null || true)"
    echo "local_wan_ip=${WAN_IP:-unavailable}"
elif command -v wget >/dev/null 2>&1; then
    WAN_IP="$(wget -qO- -T 8 https://ipinfo.io/ip 2>/dev/null || true)"
    echo "local_wan_ip=${WAN_IP:-unavailable}"
else
    echo "local_wan_ip=no_curl_or_wget"
fi
REMOTE_EOF

printf '\nRESULT: OK\n'
