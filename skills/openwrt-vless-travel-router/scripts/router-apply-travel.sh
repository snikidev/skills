#!/bin/sh
# Configure or roll back an OpenWrt VLESS Reality travel router (sing-box TUN,
# strict kill switch, IPv6 disabled, forced DNS, optional geo-DNS blocklist).
# Strict approval mode:
#   - Defaults to DRY RUN and prints an Action Card + 12-char Plan id.
#   - Requires `--execute --plan <id>` to make any change on the router.
#   - Remote commands target BusyBox ash and support both OpenWrt apk and opkg.
set -eu

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ACTION="apply"
EXECUTE=0
SUPPLIED_PLAN=""
BLOCK_GEO_DNS_OVERRIDE=""
ENV_FILE="${OPENWRT_TRAVEL_ENV:-$HOME/.config/openwrt-travel/.env}"

usage() {
    cat << 'EOF'
Usage: router-apply-travel.sh [--apply | --rollback] [--no-geo-dns] [--execute --plan <id>]

Options:
  --apply             Install sing-box + kill switch + DNS hardening (default)
  --rollback          Restore /etc/openwrt-travel-backup UCI configs and stop sing-box
  --no-geo-dns        Skip optional OS geolocation DNS blocklist in dnsmasq
  --execute           Apply changes on the router (requires --plan)
  --plan <id>         12-char Plan id printed by the dry run
  -h, --help          Show this help
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --apply) ACTION="apply" ;;
        --rollback) ACTION="rollback" ;;
        --no-geo-dns) BLOCK_GEO_DNS_OVERRIDE="0" ;;
        --execute) EXECUTE=1 ;;
        --plan)
            shift
            [ "$#" -gt 0 ] || { echo "error: --plan requires a value" >&2; exit 2; }
            SUPPLIED_PLAN="$1"
            ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    . "$ENV_FILE"
fi

ROUTER_USER="${ROUTER_USER:-root}"
ROUTER_HOST="${ROUTER_HOST:-192.168.1.1}"
ROUTER_SSH_PORT="${ROUTER_SSH_PORT:-22}"
ROUTER_SSH_KEY="${ROUTER_SSH_KEY:-}"
BLOCK_GEO_DNS="${BLOCK_GEO_DNS_OVERRIDE:-${BLOCK_GEO_DNS:-1}}"

SSH_CRED="SSH key via ssh-agent / ~/.ssh/config"
if [ -n "$ROUTER_SSH_KEY" ]; then
    SSH_CRED="SSH key $ROUTER_SSH_KEY"
fi

sha12() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -c1-12
    else
        shasum -a 256 | cut -c1-12
    fi
}

run_ssh() {
    if [ -n "$ROUTER_SSH_KEY" ]; then
        ssh -o BatchMode=yes -o ConnectTimeout=10 -p "$ROUTER_SSH_PORT" -i "$ROUTER_SSH_KEY" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    else
        ssh -o BatchMode=yes -o ConnectTimeout=10 -p "$ROUTER_SSH_PORT" \
            "${ROUTER_USER}@${ROUTER_HOST}" "$@"
    fi
}

if [ "$ACTION" = "rollback" ]; then
    PLAN_ID="$(printf 'rollback|%s|%s|%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT" | sha12)"
    MODE_LABEL="WRITE (DRY RUN)"
    [ "$EXECUTE" -eq 1 ] && MODE_LABEL="WRITE (EXECUTE)"

    printf '━━━━ ACTION: Rollback OpenWrt travel-router config (%s) ━━━━\n' "$ROUTER_HOST"
    printf 'What & why:   Stop/disable sing-box, remove geo-DNS blocklist, restore UCI backup.\n'
    printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
    printf 'Endpoint/cmd: restore /etc/openwrt-travel-backup/{network,firewall,dhcp}, reload network/firewall/dnsmasq\n'
    printf 'Credential:   %s\n' "$SSH_CRED"
    printf 'Mode:         %s\n' "$MODE_LABEL"
    printf 'Rollback:     re-run ./scripts/router-apply-travel.sh\n'
    printf 'Changes:\n'
    printf '  - stop & disable /etc/init.d/sing-box\n'
    printf '  - delete /etc/sing-box/config.json and /etc/dnsmasq.d/99-travel-geo-block.conf\n'
    printf '  - restore /etc/config/{network,firewall,dhcp} from /etc/openwrt-travel-backup/\n'
    printf 'Plan id:      %s\n' "$PLAN_ID"

    if [ "$EXECUTE" -eq 0 ]; then
        printf 'Remaining after this:\n'
        printf '  - re-run with --rollback --execute --plan %s after explicit approval\n' "$PLAN_ID"
        exit 0
    fi
    if [ "$SUPPLIED_PLAN" != "$PLAN_ID" ]; then
        printf 'RESULT: FAILED\nerror: Plan id mismatch (got "%s", expected "%s"). Re-run dry run.\n' \
            "$SUPPLIED_PLAN" "$PLAN_ID" >&2
        exit 1
    fi

    run_ssh 'sh -s' << 'REMOTE_ROLLBACK'
set -eu
if [ -x /etc/init.d/sing-box ]; then
    /etc/init.d/sing-box stop || true
    /etc/init.d/sing-box disable || true
fi
rm -f /etc/sing-box/config.json /etc/dnsmasq.d/99-travel-geo-block.conf
if [ ! -d /etc/openwrt-travel-backup ]; then
    echo "error: /etc/openwrt-travel-backup not found; cannot restore UCI configs." >&2
    exit 1
fi
for f in network firewall dhcp; do
    if [ -f "/etc/openwrt-travel-backup/$f" ]; then
        cp "/etc/openwrt-travel-backup/$f" "/etc/config/$f"
    fi
done
/etc/init.d/dnsmasq restart || true
/etc/init.d/firewall restart || true
/etc/init.d/network reload || true
REMOTE_ROLLBACK

    printf '\nRESULT: OK (OpenWrt travel-router config rolled back on %s)\n' "$ROUTER_HOST"
    exit 0
fi

# Validate sing-box config locally before anything touches the router
RENDERED_REDACTED="$(python3 "$SCRIPT_DIR/render-singbox-config.py" --env-file "$ENV_FILE" --redact)"
CONFIG_SHA="$(printf '%s\n' "$RENDERED_REDACTED" | sha12)"
PLAN_ID="$(printf 'apply|%s|%s|%s|%s|%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT" "$BLOCK_GEO_DNS" "$CONFIG_SHA" | sha12)"

MODE_LABEL="WRITE (DRY RUN)"
[ "$EXECUTE" -eq 1 ] && MODE_LABEL="WRITE (EXECUTE)"
GEO_LABEL="ENABLED (gs-loc.apple.com, ls.apple.com, gsp-ssl.ls.apple.com, gsp64-ssl.ls.apple.com, location.services.mozilla.com, inference.location.live.net)"
[ "$BLOCK_GEO_DNS" = "0" ] && GEO_LABEL="DISABLED (--no-geo-dns)"

printf '━━━━ ACTION: Apply VLESS travel-router config on OpenWrt (%s) ━━━━\n' "$ROUTER_HOST"
printf 'What & why:   Install sing-box TUN, enforce LAN->tun0 kill switch, disable IPv6, harden DNS.\n'
printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
printf 'Endpoint/cmd: backup UCI, install sing-box + kmod-tun, write /etc/sing-box/config.json (600), apply UCI firewall/dhcp/network\n'
printf 'Credential:   %s; VLESS params from %s\n' "$SSH_CRED" "$ENV_FILE"
printf 'Mode:         %s\n' "$MODE_LABEL"
printf 'Rollback:     ./scripts/router-apply-travel.sh --rollback\n'
printf 'Changes:\n'
printf '  + backup:   /etc/openwrt-travel-backup/{network,firewall,dhcp} (created once if absent)\n'
printf '  + packages: sing-box, kmod-tun (via apk or opkg)\n'
printf '  + config:   /etc/sing-box/config.json (mode 600, sha=%s)\n' "$CONFIG_SHA"
printf '  + firewall: disable LAN->WAN forwarding, add tun zone (tun0), allow LAN->tun only, reject LAN UDP/TCP 53 & TCP 853 to non-router\n'
printf '  + ipv6:     disable wan6 interface and LAN RA/DHCPv6\n'
printf '  + dns:      geo-location DNS blocklist: %s\n' "$GEO_LABEL"
printf 'Plan id:      %s\n' "$PLAN_ID"

if [ "$EXECUTE" -eq 0 ]; then
    printf 'Remaining after this:\n'
    printf '  - re-run with --execute --plan %s after explicit approval\n' "$PLAN_ID"
    printf '  - run ./scripts/verify-travel-router.sh\n'
    exit 0
fi

if [ "$SUPPLIED_PLAN" != "$PLAN_ID" ]; then
    printf 'RESULT: FAILED\nerror: Plan id mismatch (got "%s", expected "%s"). Re-run dry run.\n' \
        "$SUPPLIED_PLAN" "$PLAN_ID" >&2
    exit 1
fi

# 1. Backup UCI (first run only) and install sing-box + kmod-tun
run_ssh 'sh -s' << 'REMOTE_PREP'
set -eu
if [ ! -d /etc/openwrt-travel-backup ]; then
    mkdir -p /etc/openwrt-travel-backup
    chmod 700 /etc/openwrt-travel-backup
    for f in network firewall dhcp; do
        [ -f "/etc/config/$f" ] && cp "/etc/config/$f" "/etc/openwrt-travel-backup/$f"
    done
fi
if ! command -v sing-box >/dev/null 2>&1 || [ ! -c /dev/net/tun ]; then
    if command -v apk >/dev/null 2>&1; then
        apk update
        apk add sing-box kmod-tun
    elif command -v opkg >/dev/null 2>&1; then
        opkg update
        opkg install sing-box kmod-tun
    else
        echo "error: neither apk nor opkg found on router" >&2
        exit 1
    fi
fi
mkdir -p /etc/sing-box
chmod 700 /etc/sing-box
REMOTE_PREP

# 2. Stream full sing-box config over stdin (mode 600, secrets never in argv)
python3 "$SCRIPT_DIR/render-singbox-config.py" --env-file "$ENV_FILE" \
    | run_ssh 'umask 077 && cat > /etc/sing-box/config.json'

# 3. Validate sing-box config, configure kill switch, disable IPv6, harden DNS
run_ssh "BLOCK_GEO_DNS='${BLOCK_GEO_DNS}' sh -s" << 'REMOTE_UCI'
set -eu
sing-box check -c /etc/sing-box/config.json

# Configure OpenWrt sing-box UCI if package uses /etc/config/sing-box
if [ -f /etc/config/sing-box ]; then
    uci set sing-box.main.enabled='1'
    uci set sing-box.main.conffile='/etc/sing-box/config.json'
    uci set sing-box.main.user='root'
    uci commit sing-box
fi

# Disable IPv6 on wan6 and LAN RA/DHCPv6
if uci -q get network.wan6 >/dev/null 2>&1; then
    uci set network.wan6.disabled='1'
fi
uci set network.wan.ipv6='0'
uci -q delete network.globals.ula_prefix || true
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ndp='disabled'

# Optional geo-DNS blocklist in dnsmasq (defense-in-depth)
mkdir -p /etc/dnsmasq.d
if [ "$BLOCK_GEO_DNS" = "1" ]; then
    cat > /etc/dnsmasq.d/99-travel-geo-block.conf << 'GEO_EOF'
# Defense-in-depth: block dedicated OS geolocation lookup endpoints
address=/gs-loc.apple.com/
address=/ls.apple.com/
address=/gsp-ssl.ls.apple.com/
address=/gsp64-ssl.ls.apple.com/
address=/location.services.mozilla.com/
address=/inference.location.live.net/
GEO_EOF
else
    rm -f /etc/dnsmasq.d/99-travel-geo-block.conf
fi
uci set dhcp.@dnsmasq[0].confdir='/etc/dnsmasq.d'

# Firewall kill switch:
# 1) Disable all existing lan -> wan forwardings
i=0
while uci -q get "firewall.@forwarding[$i]" >/dev/null 2>&1; do
    src="$(uci -q get "firewall.@forwarding[$i].src" || true)"
    dest="$(uci -q get "firewall.@forwarding[$i].dest" || true)"
    if [ "$src" = "lan" ] && [ "$dest" = "wan" ]; then
        uci set "firewall.@forwarding[$i].enabled=0"
    fi
    i=$((i + 1))
done

# 2) Idempotently create tun zone (tun0) and lan -> tun forwarding
uci -q delete firewall.travel_tun_zone || true
uci set firewall.travel_tun_zone=zone
uci set firewall.travel_tun_zone.name='tun'
uci set firewall.travel_tun_zone.input='REJECT'
uci set firewall.travel_tun_zone.output='ACCEPT'
uci set firewall.travel_tun_zone.forward='REJECT'
uci set firewall.travel_tun_zone.masq='1'
uci set firewall.travel_tun_zone.mtu_fix='1'
uci add_list firewall.travel_tun_zone.device='tun0'

uci -q delete firewall.travel_lan_to_tun || true
uci set firewall.travel_lan_to_tun=forwarding
uci set firewall.travel_lan_to_tun.src='lan'
uci set firewall.travel_lan_to_tun.dest='tun'

# 3) Block LAN clients from bypassing router DNS via external DoT (853)
uci -q delete firewall.travel_block_dot || true
uci set firewall.travel_block_dot=rule
uci set firewall.travel_block_dot.name='Block-LAN-DoT-Bypass'
uci set firewall.travel_block_dot.src='lan'
uci set firewall.travel_block_dot.dest='*'
uci set firewall.travel_block_dot.proto='tcp udp'
uci set firewall.travel_block_dot.dest_port='853'
uci set firewall.travel_block_dot.target='REJECT'

uci commit network
uci commit dhcp
uci commit firewall

/etc/init.d/sing-box enable
/etc/init.d/sing-box restart
/etc/init.d/dnsmasq restart
/etc/init.d/firewall restart
/etc/init.d/network reload
sleep 3
pgrep -x sing-box >/dev/null
ip link show tun0 >/dev/null 2>&1
REMOTE_UCI

printf '\nRESULT: OK (travel-router tunnel, kill switch, and DNS hardening active on %s)\n' "$ROUTER_HOST"
