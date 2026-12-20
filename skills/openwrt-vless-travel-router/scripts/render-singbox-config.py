#!/usr/bin/env python3
"""Render a sing-box TUN client config for an OpenWrt VLESS Reality travel router.

Reads VLESS_URL (a standard `vless://` link from vless-vpn-3xui-skill / 3x-ui)
or individual VLESS_* variables from `~/.config/openwrt-travel/.env` (or
$OPENWRT_TRAVEL_ENV). Uses Python stdlib only.

Never prints secrets when `--redact` is passed.
"""

from __future__ import annotations

import argparse
import copy
import json
import os
import sys
import urllib.parse
from pathlib import Path
from typing import Any

DEFAULT_ENV_FILE = Path.home() / ".config" / "openwrt-travel" / ".env"


def load_env_file(env_path: Path) -> None:
    if not env_path.is_file():
        return
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in {"'", '"'}:
            val = val[1:-1]
        if key and key not in os.environ:
            os.environ[key] = val


def _env(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


def mask_secret(value: str, keep: int = 4) -> str:
    if not value:
        return ""
    if len(value) <= keep * 2:
        return "*" * len(value)
    return f"{value[:keep]}…{value[-keep:]}"


def parse_vless_url(url: str) -> dict[str, Any]:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme.lower() != "vless":
        raise ValueError(f"Expected vless:// URL, got scheme {parsed.scheme!r}")
    if not parsed.username or not parsed.hostname:
        raise ValueError("VLESS URL must include UUID and server host.")
    port = parsed.port or 443
    qs = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)

    def q(key: str, default: str = "") -> str:
        vals = qs.get(key)
        return vals[0].strip() if vals else default

    security = q("security", "reality").lower()
    if security != "reality":
        raise ValueError(f"Only security=reality is supported by this template (got {security!r}).")

    return {
        "host": parsed.hostname,
        "port": int(port),
        "uuid": urllib.parse.unquote(parsed.username),
        "flow": q("flow", "xtls-rprx-vision"),
        "sni": q("sni"),
        "public_key": q("pbk"),
        "short_id": q("sid", ""),
        "fingerprint": q("fp", "chrome"),
    }


def load_vless_params() -> dict[str, Any]:
    url = _env("VLESS_URL")
    if url:
        params = parse_vless_url(url)
    else:
        port_raw = _env("VLESS_PORT", "443") or "443"
        params = {
            "host": _env("VLESS_HOST"),
            "port": int(port_raw),
            "uuid": _env("VLESS_UUID"),
            "flow": _env("VLESS_FLOW", "xtls-rprx-vision") or "xtls-rprx-vision",
            "sni": _env("VLESS_SNI"),
            "public_key": _env("VLESS_PUBLIC_KEY"),
            "short_id": _env("VLESS_SHORT_ID"),
            "fingerprint": _env("VLESS_FINGERPRINT", "chrome") or "chrome",
        }

    missing = [k for k in ("host", "uuid", "sni", "public_key") if not params.get(k)]
    if missing:
        raise ValueError(
            f"Missing required VLESS parameter(s): {', '.join(missing)}. "
            "Set VLESS_URL or VLESS_* in ~/.config/openwrt-travel/.env."
        )
    return params


def build_singbox_config(
    params: dict[str, Any], *, doh_server: str = "1.1.1.1", lan_cidr: str = "192.168.1.0/24"
) -> dict[str, Any]:
    vless_outbound: dict[str, Any] = {
        "type": "vless",
        "tag": "vless-out",
        "server": params["host"],
        "server_port": params["port"],
        "uuid": params["uuid"],
        "flow": params["flow"],
        "packet_encoding": "xudp",
        "tls": {
            "enabled": True,
            "server_name": params["sni"],
            "utls": {
                "enabled": True,
                "fingerprint": params["fingerprint"],
            },
            "reality": {
                "enabled": True,
                "public_key": params["public_key"],
                "short_id": params["short_id"],
            },
        },
    }

    return {
        "log": {
            "level": "warn",
            "timestamp": True,
        },
        "dns": {
            "servers": [
                {
                    "tag": "dns-tunnel",
                    "address": f"https://{doh_server}/dns-query",
                    "address_resolver": "dns-bootstrap",
                    "detour": "vless-out",
                },
                {
                    "tag": "dns-bootstrap",
                    "address": "1.1.1.1",
                    "detour": "direct",
                },
            ],
            "final": "dns-tunnel",
            "strategy": "ipv4_only",
        },
        "inbounds": [
            {
                "type": "tun",
                "tag": "tun-in",
                "interface_name": "tun0",
                "inet4_address": "172.19.0.1/30",
                "mtu": 1400,
                "auto_route": True,
                "strict_route": True,
                "stack": "system",
                "sniff": True,
                "sniff_override_destination": False,
                "route_exclude_address": [
                    lan_cidr,
                ],
            }
        ],
        "outbounds": [
            vless_outbound,
            {
                "type": "direct",
                "tag": "direct",
            },
            {
                "type": "dns",
                "tag": "dns-out",
            },
            {
                "type": "block",
                "tag": "block",
            },
        ],
        "route": {
            "auto_detect_interface": True,
            "final": "vless-out",
            "rules": [
                {
                    "protocol": "dns",
                    "outbound": "dns-out",
                },
                {
                    "ip_cidr": [lan_cidr, "127.0.0.0/8"],
                    "outbound": "direct",
                },
                {
                    "ip_cidr": ["::/0"],
                    "outbound": "block",
                },
            ],
        },
    }


def redact_config(cfg: dict[str, Any]) -> dict[str, Any]:
    redacted = copy.deepcopy(cfg)
    for out in redacted.get("outbounds") or []:
        if "uuid" in out:
            out["uuid"] = mask_secret(str(out["uuid"]))
        reality = (out.get("tls") or {}).get("reality") or {}
        if "public_key" in reality:
            reality["public_key"] = mask_secret(str(reality["public_key"]))
        if "short_id" in reality and reality["short_id"]:
            reality["short_id"] = mask_secret(str(reality["short_id"]), keep=2)
    return redacted


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Render a sing-box TUN config for an OpenWrt VLESS Reality travel router."
    )
    parser.add_argument(
        "--env-file",
        default=os.environ.get("OPENWRT_TRAVEL_ENV", str(DEFAULT_ENV_FILE)),
        help="Path to env file (default: ~/.config/openwrt-travel/.env).",
    )
    parser.add_argument(
        "--redact",
        action="store_true",
        help="Mask UUID, Reality public_key, and short_id for safe terminal display.",
    )
    args = parser.parse_args(argv)

    load_env_file(Path(args.env_file).expanduser())
    params = load_vless_params()
    doh_server = _env("TUNNEL_DOH_SERVER", "1.1.1.1") or "1.1.1.1"
    lan_cidr = _env("LAN_CIDR", "192.168.1.0/24") or "192.168.1.0/24"
    cfg = build_singbox_config(params, doh_server=doh_server, lan_cidr=lan_cidr)
    if args.redact:
        cfg = redact_config(cfg)
    json.dump(cfg, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        raise SystemExit(2) from exc
