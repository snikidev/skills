#!/bin/sh
# Read-only preflight check on a GL.iNet GL-MT5000 (Brume 3) / ARM64 OpenWrt router.
# Checks SSH, CPU arch, firmware, free storage/RAM, active VPN client conflicts,
# existing xray-bridge state, and current home residential WAN IP.
set -eu

ENV_FILE="${GLINET_EXIT_ENV:-$HOME/.config/glinet-exit/.env}"
if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    . "$ENV_FILE"
fi

ROUTER_USER="${ROUTER_USER:-root}"
ROUTER_HOST="${ROUTER_HOST:-192.168.8.1}"
ROUTER_SSH_PORT="${ROUTER_SSH_PORT:-22}"
ROUTER_SSH_KEY="${ROUTER_SSH_KEY:-}"

SSH_CRED="SSH key via ssh-agent / ~/.ssh/config"
if [ -n "$ROUTER_SSH_KEY" ]; then
    SSH_CRED="SSH key $ROUTER_SSH_KEY"
fi

printf '━━━━ ACTION: Preflight GL.iNet router (%s@%s) ━━━━\n' "$ROUTER_USER" "$ROUTER_HOST"
printf 'What & why:   Verify ARM64 arch, free space, VPN client conflicts, and home WAN IP.\n'
printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
printf 'Endpoint/cmd: uname -m, df -h, free -m, /etc/glversion, active wg/ovpn check, ipinfo.io\n'
printf 'Credential:   %s\n' "$SSH_CRED"
printf 'Mode:         READ-ONLY\n'
printf 'Rollback:     none (read-only)\n\n'

# Build SSH invocation without eval
run_ssh() {
    if [ -n "$ROUTER_SSH_KEY" ]; then
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" -i "$ROUTER_SSH_KEY" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    else
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    fi
}

# Remote snippet targets BusyBox ash
run_ssh 'sh -s' << 'REMOTE_EOF'
set -eu
echo "arch=$(uname -m)"
if [ -f /etc/glversion ]; then
    printf 'gl_firmware=%s\n' "$(cat /etc/glversion)"
fi
if [ -f /etc/openwrt_release ]; then
    grep -E '^DISTRIB_(DESCRIPTION|RELEASE|TARGET)=' /etc/openwrt_release || true
fi
echo "--- storage ---"
df -h / /overlay 2>/dev/null || df -h /
echo "--- memory ---"
free -m 2>/dev/null || cat /proc/meminfo | head -n 5
echo "--- existing xray ---"
if [ -x /usr/bin/xray ]; then
    /usr/bin/xray version | head -n 1 || true
else
    echo "xray=not_installed"
fi
if [ -x /etc/init.d/xray-bridge ]; then
    echo "xray_bridge_init=present"
else
    echo "xray_bridge_init=absent"
fi
echo "--- active router vpn check ---"
if ip link show wgclient >/dev/null 2>&1 || ip link show ovpnclient >/dev/null 2>&1; then
    echo "WARNING: An outbound VPN client interface (wgclient/ovpnclient) is UP on this router."
    echo "WARNING: Disable it or exclude router traffic, or direct egress will not use your home ISP."
else
    echo "vpn_client_conflict=none_detected"
fi
echo "--- home wan ip ---"
if command -v curl >/dev/null 2>&1; then
    WAN_IP="$(curl -fsS --max-time 8 https://ipinfo.io/ip 2>/dev/null || true)"
    echo "home_wan_ip=${WAN_IP:-unavailable}"
elif command -v wget >/dev/null 2>&1; then
    WAN_IP="$(wget -qO- -T 8 https://ipinfo.io/ip 2>/dev/null || true)"
    echo "home_wan_ip=${WAN_IP:-unavailable}"
else
    echo "home_wan_ip=no_curl_or_wget"
fi
REMOTE_EOF

printf '\nRESULT: OK\n'
