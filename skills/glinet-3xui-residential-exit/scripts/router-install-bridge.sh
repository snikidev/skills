#!/bin/sh
# Install or uninstall xray-bridge on a GL.iNet GL-MT5000 (ARM64 OpenWrt).
# Strict approval mode:
#   - Defaults to DRY RUN and prints an Action Card + 12-char Plan id.
#   - Requires `--execute --plan <id>` to make any change on the router.
#   - Remote commands target BusyBox ash; never prints secrets.
set -eu

ACTION="install"
EXECUTE=0
SUPPLIED_PLAN=""
ENV_FILE="${GLINET_EXIT_ENV:-$HOME/.config/glinet-exit/.env}"
PARAMS_FILE="${GLINET_BRIDGE_PARAMS:-$HOME/.config/glinet-exit/bridge-params.env}"

usage() {
    cat << 'EOF'
Usage: router-install-bridge.sh [--install | --uninstall] [--execute --plan <id>]

Options:
  --install           Install/update xray-core and xray-bridge service (default)
  --uninstall         Stop/disable xray-bridge and remove all 3 installed paths
  --execute           Apply changes on the router (requires --plan)
  --plan <id>         12-char Plan id printed by the dry run
  -h, --help          Show this help
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --install) ACTION="install" ;;
        --uninstall) ACTION="uninstall" ;;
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
if [ -f "$PARAMS_FILE" ]; then
    # shellcheck disable=SC1090
    . "$PARAMS_FILE"
fi

ROUTER_USER="${ROUTER_USER:-root}"
ROUTER_HOST="${ROUTER_HOST:-192.168.8.1}"
ROUTER_SSH_PORT="${ROUTER_SSH_PORT:-22}"
ROUTER_SSH_KEY="${ROUTER_SSH_KEY:-}"

VPS_PUBLIC_HOST="${VPS_PUBLIC_HOST:-}"
BRIDGE_PORT="${BRIDGE_PORT:-8443}"
BRIDGE_UUID="${BRIDGE_UUID:-}"
BRIDGE_SHORT_ID="${BRIDGE_SHORT_ID:-}"
REALITY_SNI="${REALITY_SNI:-www.cloudflare.com}"
REALITY_PUBLIC_KEY="${REALITY_PUBLIC_KEY:-}"
XRAY_VERSION="${XRAY_VERSION:-v26.2.6}"
XRAY_SHA256="${XRAY_SHA256:-}"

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

if [ "$ACTION" = "uninstall" ]; then
    PLAN_ID="$(printf 'uninstall|%s|%s|%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT" | sha12)"
    MODE_LABEL="WRITE (DRY RUN)"
    [ "$EXECUTE" -eq 1 ] && MODE_LABEL="WRITE (EXECUTE)"

    printf '━━━━ ACTION: Uninstall xray-bridge from GL-MT5000 ━━━━\n'
    printf 'What & why:   Stop/disable xray-bridge and remove installed binary, config, and init script.\n'
    printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
    printf 'Endpoint/cmd: /etc/init.d/xray-bridge stop/disable; rm -rf /etc/xray-bridge /etc/init.d/xray-bridge /usr/bin/xray\n'
    printf 'Credential:   %s\n' "$SSH_CRED"
    printf 'Mode:         %s\n' "$MODE_LABEL"
    printf 'Rollback:     re-run ./scripts/router-install-bridge.sh\n'
    printf 'Changes:\n'
    printf '  - stop & disable /etc/init.d/xray-bridge\n'
    printf '  - delete /etc/init.d/xray-bridge\n'
    printf '  - delete /etc/xray-bridge/config.json\n'
    printf '  - delete /usr/bin/xray\n'
    printf 'Plan id:      %s\n' "$PLAN_ID"

    if [ "$EXECUTE" -eq 0 ]; then
        printf 'Remaining after this:\n'
        printf '  - re-run with --uninstall --execute --plan %s after explicit approval\n' "$PLAN_ID"
        exit 0
    fi
    if [ "$SUPPLIED_PLAN" != "$PLAN_ID" ]; then
        printf 'RESULT: FAILED\nerror: Plan id mismatch (got "%s", expected "%s"). Re-run dry run.\n' \
            "$SUPPLIED_PLAN" "$PLAN_ID" >&2
        exit 1
    fi

    run_ssh 'sh -s' << 'REMOTE_UNINSTALL'
set -eu
if [ -x /etc/init.d/xray-bridge ]; then
    /etc/init.d/xray-bridge stop || true
    /etc/init.d/xray-bridge disable || true
fi
rm -rf /etc/xray-bridge /etc/init.d/xray-bridge /usr/bin/xray
REMOTE_UNINSTALL
    printf '\nRESULT: OK (xray-bridge uninstalled from %s)\n' "$ROUTER_HOST"
    exit 0
fi

# Validate required bridge params for install
missing=""
[ -n "$VPS_PUBLIC_HOST" ] || missing="$missing VPS_PUBLIC_HOST"
[ -n "$BRIDGE_UUID" ] || missing="$missing BRIDGE_UUID"
[ -n "$REALITY_PUBLIC_KEY" ] || missing="$missing REALITY_PUBLIC_KEY"
if [ -n "$missing" ]; then
    printf 'error: missing required values:%s\n' "$missing" >&2
    printf 'Run vps-configure-reverse.py configure --execute first, or populate %s and %s.\n' \
        "$ENV_FILE" "$PARAMS_FILE" >&2
    exit 2
fi

PLAN_ID="$(
    printf 'install|%s|%s|%s|%s|%s|%s|%s|%s\n' \
        "$ROUTER_USER" "$ROUTER_HOST" "$VPS_PUBLIC_HOST" "$BRIDGE_PORT" \
        "$REALITY_SNI" "$XRAY_VERSION" "$XRAY_SHA256" "$BRIDGE_SHORT_ID" | sha12
)"

MODE_LABEL="WRITE (DRY RUN)"
[ "$EXECUTE" -eq 1 ] && MODE_LABEL="WRITE (EXECUTE)"
SHA_NOTE="UNVERIFIED (set XRAY_SHA256 in $ENV_FILE to enforce checksum)"
if [ -n "$XRAY_SHA256" ]; then
    SHA_NOTE="SHA256 pinned ($XRAY_SHA256)"
fi

printf '━━━━ ACTION: Install xray-bridge on GL-MT5000 (%s) ━━━━\n' "$ROUTER_HOST"
printf 'What & why:   Install Xray-core (%s) alongside stock GL.iNet OS and start VLESS reverse bridge.\n' "$XRAY_VERSION"
printf 'Transport:    SSH (BatchMode=yes) -> %s@%s:%s\n' "$ROUTER_USER" "$ROUTER_HOST" "$ROUTER_SSH_PORT"
printf 'Endpoint/cmd: download Xray-linux-arm64-v8a.zip -> /usr/bin/xray, write /etc/xray-bridge/config.json (600) + /etc/init.d/xray-bridge\n'
printf 'Credential:   %s; bridge params from %s\n' "$SSH_CRED" "$PARAMS_FILE"
printf 'Mode:         %s\n' "$MODE_LABEL"
printf 'Rollback:     ./scripts/router-install-bridge.sh --uninstall\n'
printf 'Changes:\n'
printf '  + binary:  /usr/bin/xray (%s, %s)\n' "$XRAY_VERSION" "$SHA_NOTE"
printf '  + config:  /etc/xray-bridge/config.json (mode 600, dials %s:%s sni=%s)\n' "$VPS_PUBLIC_HOST" "$BRIDGE_PORT" "$REALITY_SNI"
printf '  + guard:   block RFC1918 + loopback (10/8, 172.16/12, 192.168/16, 127/8) from reverse tunnel\n'
printf '  + service: /etc/init.d/xray-bridge (procd, respawn enabled, auto-start on boot)\n'
printf 'Plan id:      %s\n' "$PLAN_ID"

if [ "$EXECUTE" -eq 0 ]; then
    printf 'Remaining after this:\n'
    printf '  - re-run with --execute --plan %s after explicit approval\n' "$PLAN_ID"
    printf '  - run ./scripts/verify-exit.sh\n'
    exit 0
fi

if [ "$SUPPLIED_PLAN" != "$PLAN_ID" ]; then
    printf 'RESULT: FAILED\nerror: Plan id mismatch (got "%s", expected "%s"). Re-run dry run.\n' \
        "$SUPPLIED_PLAN" "$PLAN_ID" >&2
    exit 1
fi

# 1. Install pinned Xray-core binary on the router (BusyBox ash)
run_ssh "XRAY_VERSION='${XRAY_VERSION}' XRAY_SHA256='${XRAY_SHA256}' sh -s" << 'REMOTE_BIN'
set -eu
ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ]; then
    echo "error: expected aarch64 router, got $ARCH" >&2
    exit 1
fi
if ! command -v curl >/dev/null 2>&1 || ! command -v unzip >/dev/null 2>&1; then
    opkg update
    opkg install curl unzip ca-bundle
fi
URL="https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}/Xray-linux-arm64-v8a.zip"
rm -f /tmp/xray.zip
curl -fsSL -o /tmp/xray.zip "$URL"
if [ -n "$XRAY_SHA256" ]; then
    ACTUAL="$(sha256sum /tmp/xray.zip | awk '{print $1}')"
    if [ "$ACTUAL" != "$XRAY_SHA256" ]; then
        rm -f /tmp/xray.zip
        echo "error: SHA256 mismatch (got $ACTUAL, expected $XRAY_SHA256)" >&2
        exit 1
    fi
fi
unzip -o /tmp/xray.zip xray -d /usr/bin/ >/dev/null
chmod 755 /usr/bin/xray
rm -f /tmp/xray.zip
/usr/bin/xray version | head -n 1
REMOTE_BIN

# 2. Stream config.json over stdin so secrets never appear in remote ps/argv
run_ssh 'mkdir -p /etc/xray-bridge && chmod 700 /etc/xray-bridge && umask 077 && cat > /etc/xray-bridge/config.json' << EOF
{
  "log": {
    "loglevel": "warning"
  },
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "${VPS_PUBLIC_HOST}",
            "port": ${BRIDGE_PORT},
            "users": [
              {
                "id": "${BRIDGE_UUID}",
                "flow": "xtls-rprx-vision",
                "encryption": "none"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "serverName": "${REALITY_SNI}",
          "fingerprint": "chrome",
          "publicKey": "${REALITY_PUBLIC_KEY}",
          "shortId": "${BRIDGE_SHORT_ID}"
        }
      },
      "reverse": {
        "tag": "from-vps"
      }
    },
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {
        "domainStrategy": "UseIP"
      }
    },
    {
      "tag": "block",
      "protocol": "blackhole"
    }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "inboundTag": ["from-vps"],
        "ip": [
          "10.0.0.0/8",
          "172.16.0.0/12",
          "192.168.0.0/16",
          "127.0.0.0/8"
        ],
        "outboundTag": "block"
      },
      {
        "type": "field",
        "inboundTag": ["from-vps"],
        "outboundTag": "direct"
      }
    ]
  }
}
EOF

# 3. Validate config, install procd init script, enable & start
run_ssh 'sh -s' << 'REMOTE_SVC'
set -eu
/usr/bin/xray run -test -c /etc/xray-bridge/config.json
cat > /etc/init.d/xray-bridge << 'INIT_EOF'
#!/bin/sh /etc/rc.common

START=99
STOP=10
USE_PROCD=1

start_service() {
    procd_open_instance
    procd_set_param command /usr/bin/xray run -c /etc/xray-bridge/config.json
    procd_set_param respawn 3600 5 0
    procd_set_param stdout 1
    procd_set_param stderr 1
    procd_close_instance
}
INIT_EOF
chmod 755 /etc/init.d/xray-bridge
/etc/init.d/xray-bridge enable
/etc/init.d/xray-bridge restart
sleep 2
pgrep -f '/usr/bin/xray run -c /etc/xray-bridge/config.json' >/dev/null
REMOTE_SVC

printf '\nRESULT: OK (xray-bridge installed and running on %s)\n' "$ROUTER_HOST"
