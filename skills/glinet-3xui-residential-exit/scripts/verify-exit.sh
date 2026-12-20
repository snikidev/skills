#!/bin/sh
# Read-only end-to-end verification of the GL-MT5000 + 3x-ui residential exit.
# Uses `curl -K -` via stdin so proxy passwords never appear in ps/argv.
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

VPS_SSH="${VPS_SSH:-}"
VPS_PUBLIC_HOST="${VPS_PUBLIC_HOST:-}"
SOCKS_PORT="${SOCKS_PORT:-1080}"
HTTP_PORT="${HTTP_PORT:-8080}"
PROXY_USER="${PROXY_USER:-}"
PROXY_PASS="${PROXY_PASS:-}"

printf '━━━━ ACTION: Verify residential exit & LAN isolation ━━━━\n'
printf 'What & why:   Confirm xray-bridge is running, proxy exits via home ISP IP, and home LAN is blocked.\n'
printf 'Transport:    SSH -> %s@%s, optional SSH -> %s, local curl via VPS proxy\n' \
    "$ROUTER_USER" "$ROUTER_HOST" "${VPS_SSH:-skipped}"
printf 'Endpoint/cmd: pgrep xray-bridge, https://ipinfo.io/json, blocked probe to http://%s/\n' "$ROUTER_HOST"
printf 'Credential:   SSH key + env PROXY_USER/PROXY_PASS from %s (passed via curl -K -)\n' "$ENV_FILE"
printf 'Mode:         READ-ONLY\n'
printf 'Rollback:     none (read-only)\n\n'

run_router_ssh() {
    if [ -n "$ROUTER_SSH_KEY" ]; then
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" -i "$ROUTER_SSH_KEY" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    else
        ssh -o BatchMode=yes -o ConnectTimeout=8 -p "$ROUTER_SSH_PORT" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    fi
}

echo "1) Checking xray-bridge process on router..."
if run_router_ssh "pgrep -f '/usr/bin/xray run -c /etc/xray-bridge/config.json' >/dev/null"; then
    echo "   router_xray_bridge=RUNNING"
else
    echo "   router_xray_bridge=STOPPED" >&2
    echo "RESULT: FAILED" >&2
    exit 1
fi

HOME_IP="$(run_router_ssh 'curl -fsS --max-time 8 https://ipinfo.io/ip 2>/dev/null || true')"
echo "   router_home_ip=${HOME_IP:-unknown}"

VPS_IP=""
if [ -n "$VPS_SSH" ]; then
    echo "2) Checking direct VPS egress IP..."
    VPS_IP="$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$VPS_SSH" 'curl -fsS --max-time 8 https://ipinfo.io/ip 2>/dev/null || true')"
    echo "   vps_direct_ip=${VPS_IP:-unknown}"
fi

check_proxy() {
    SCHEME="$1"
    PORT="$2"
    LABEL="$3"
    if [ -z "$VPS_PUBLIC_HOST" ] || [ "$PORT" -le 0 ] 2>/dev/null; then
        return 0
    fi
    echo "3) Testing $LABEL proxy (${VPS_PUBLIC_HOST}:${PORT})..."
    OUT="$(
        printf 'proxy = "%s://%s:%s"\nproxy-user = "%s:%s"\n' \
            "$SCHEME" "$VPS_PUBLIC_HOST" "$PORT" "$PROXY_USER" "$PROXY_PASS" \
        | curl -fsS --max-time 15 -K - https://ipinfo.io/json
    )"
    PROXY_IP="$(printf '%s\n' "$OUT" | sed -n 's/.*"ip"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    PROXY_ORG="$(printf '%s\n' "$OUT" | sed -n 's/.*"org"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    echo "   ${LABEL}_exit_ip=${PROXY_IP:-unknown} org=${PROXY_ORG:-unknown}"

    if [ -n "$VPS_IP" ] && [ "$PROXY_IP" = "$VPS_IP" ]; then
        echo "   ERROR: $LABEL exit IP matches VPS IP ($VPS_IP) — traffic is NOT exiting via home router!" >&2
        exit 1
    fi
    if [ -n "$HOME_IP" ] && [ "$PROXY_IP" != "$HOME_IP" ]; then
        echo "   WARNING: $LABEL exit IP ($PROXY_IP) differs from router WAN IP ($HOME_IP)." >&2
    fi

    echo "4) Testing LAN isolation via $LABEL (http://${ROUTER_HOST}/ must fail)..."
    if printf 'proxy = "%s://%s:%s"\nproxy-user = "%s:%s"\n' \
        "$SCHEME" "$VPS_PUBLIC_HOST" "$PORT" "$PROXY_USER" "$PROXY_PASS" \
        | curl -fsS --max-time 5 -K - "http://${ROUTER_HOST}/" >/dev/null 2>&1; then
        echo "   ERROR: Home router admin panel was reachable through the proxy! Check RFC1918 block rule." >&2
        exit 1
    else
        echo "   lan_isolation_${LABEL}=BLOCKED (OK)"
    fi
}

if [ -n "$PROXY_USER" ] && [ -n "$PROXY_PASS" ]; then
    [ "$SOCKS_PORT" -gt 0 ] 2>/dev/null && check_proxy "socks5h" "$SOCKS_PORT" "socks5"
    [ "$HTTP_PORT" -gt 0 ] 2>/dev/null && check_proxy "http" "$HTTP_PORT" "http"
else
    echo "3) PROXY_USER/PROXY_PASS unset — skipping SOCKS5/HTTP proxy probes (test via your VLESS client)."
fi

printf '\nRESULT: OK\n'
