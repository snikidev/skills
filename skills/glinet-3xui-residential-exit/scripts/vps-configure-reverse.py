#!/usr/bin/env python3
"""Configure 3x-ui (v3.11.0 / Xray >= v25.3.6) for a GL.iNet residential exit.

Uses Xray's VLESS Simplified Reverse Proxy:
  - Adds a dedicated VLESS+Reality inbound (`vless-bridge-in`) in the Xray
    template with a reverse client (`reverse: {"tag": "<bridge_tag>"}`).
  - Depending on --mode:
      proxy           Create/reuse authenticated SOCKS5 and/or HTTP panel
                      inbounds and route their inboundTags to <bridge_tag>.
      replace-iproyal Route existing non-API/non-private VLESS traffic to
                      <bridge_tag> instead of a paid `iproyal` SOCKS outbound.
      both            Do both.

Strict safety guarantees:
  - Every command prints an Action Card (transport, endpoint, credential by
    name/source, mode, rollback, redacted changes).
  - Writes default to DRY RUN and print a 12-char Plan id derived from the
    current panel state and the proposed changes.
  - Execution requires `--execute --plan <id>`; any state drift invalidates
    the plan id and aborts without writing.
  - Before any write, the current Xray template is snapshotted (chmod 600)
    for concrete rollback via `rollback --snapshot <file>`.
  - Bridge secrets (UUID, Reality publicKey) are written only to a mode-600
    file (`~/.config/glinet-exit/bridge-params.env`), never printed to stdout.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import os
import secrets
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR / "_vendor"))

from xui_api import XUIClient, XUIError, find_inbound, mask_secret  # noqa: E402

DEFAULT_CONFIG_DIR = Path.home() / ".config" / "glinet-exit"
DEFAULT_ENV_FILE = DEFAULT_CONFIG_DIR / ".env"
BRIDGE_INBOUND_TAG = "vless-bridge-in"


def load_env_file(env_path: Path) -> None:
    """Load simple KEY=VALUE lines from env_path into os.environ (without overwriting)."""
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


def _env_int(name: str, default: int) -> int:
    raw = _env(name, str(default))
    try:
        return int(raw)
    except ValueError as exc:
        raise XUIError(f"Invalid integer for {name}: {raw!r}") from exc


def credential_summary(env_path: Path) -> str:
    src = str(env_path) if env_path.is_file() else "process environment"
    if _env("XUI_API_TOKEN"):
        return f"Bearer token (env XUI_API_TOKEN from {src})"
    if _env("XUI_USERNAME") and _env("XUI_PASSWORD"):
        return f"Session login (env XUI_USERNAME/XUI_PASSWORD from {src})"
    return f"UNSET (configure {src})"


def compute_plan_id(payload: Any) -> str:
    canonical = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()[:12]


def write_private_file(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(path.parent, 0o700)
    except OSError:
        pass
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write(content)


def print_card(
    *,
    title: str,
    what: str,
    transport: str,
    endpoint: str,
    credential: str,
    mode: str,
    rollback: str,
    changes: Optional[list[str]] = None,
    plan_id: Optional[str] = None,
    remaining: Optional[list[str]] = None,
) -> None:
    print(f"━━━━ {title} ━━━━")
    print(f"What & why:   {what}")
    print(f"Transport:    {transport}")
    print(f"Endpoint/cmd: {endpoint}")
    print(f"Credential:   {credential}")
    print(f"Mode:         {mode}")
    print(f"Rollback:     {rollback}")
    if changes:
        print("Changes:")
        for line in changes:
            print(f"  {line}")
    if plan_id:
        print(f"Plan id:      {plan_id}")
    if remaining:
        print("Remaining after this:")
        for item in remaining:
            print(f"  - {item}")


def redact_template(template: dict[str, Any]) -> dict[str, Any]:
    redacted = copy.deepcopy(template)
    for inbound in redacted.get("inbounds") or []:
        settings = inbound.get("settings") or {}
        for client in settings.get("clients") or []:
            if "id" in client:
                client["id"] = mask_secret(str(client["id"]), keep=4)
        for account in settings.get("accounts") or []:
            if "pass" in account:
                account["pass"] = mask_secret(str(account["pass"]))
        stream = inbound.get("streamSettings") or {}
        reality = stream.get("realitySettings") or {}
        if "privateKey" in reality:
            reality["privateKey"] = mask_secret(str(reality["privateKey"]), keep=4)
    for outbound in redacted.get("outbounds") or []:
        for server in (outbound.get("settings") or {}).get("servers") or []:
            for user in server.get("users") or []:
                if "pass" in user:
                    user["pass"] = mask_secret(str(user["pass"]))
    return redacted


def extract_existing_bridge(template: dict[str, Any]) -> Optional[dict[str, Any]]:
    for inbound in template.get("inbounds") or []:
        if inbound.get("tag") == BRIDGE_INBOUND_TAG:
            return inbound
    return None


def build_bridge_inbound(
    *,
    port: int,
    bridge_uuid: str,
    bridge_tag: str,
    sni: str,
    dest: str,
    private_key: str,
    short_id: str,
) -> dict[str, Any]:
    return {
        "tag": BRIDGE_INBOUND_TAG,
        "listen": "0.0.0.0",
        "port": port,
        "protocol": "vless",
        "settings": {
            "decryption": "none",
            "clients": [
                {
                    "id": bridge_uuid,
                    "flow": "xtls-rprx-vision",
                    "reverse": {
                        "tag": bridge_tag,
                    },
                }
            ],
        },
        "streamSettings": {
            "network": "tcp",
            "security": "reality",
            "realitySettings": {
                "dest": dest,
                "serverNames": [sni],
                "privateKey": private_key,
                "shortIds": [short_id],
            },
        },
    }


def upsert_template_inbound(
    template: dict[str, Any], inbound: dict[str, Any]
) -> None:
    inbounds = [
        item
        for item in (template.get("inbounds") or [])
        if item.get("tag") != inbound["tag"]
    ]
    inbounds.append(inbound)
    template["inbounds"] = inbounds


def build_panel_proxy_inbound(
    *, protocol: str, port: int, user: str, password: str, remark: str
) -> dict[str, Any]:
    if protocol == "socks":
        settings = {
            "auth": "password",
            "accounts": [{"user": user, "pass": password}],
            "udp": True,
            "ip": "127.0.0.1",
        }
    elif protocol == "http":
        settings = {
            "accounts": [{"user": user, "pass": password}],
            "allowTransparent": False,
        }
    else:
        raise XUIError(f"Unsupported proxy inbound protocol: {protocol}")

    return {
        "up": 0,
        "down": 0,
        "total": 0,
        "remark": remark,
        "enable": True,
        "expiryTime": 0,
        "listen": "",
        "port": port,
        "protocol": protocol,
        "settings": json.dumps(settings, ensure_ascii=False),
        "streamSettings": json.dumps({}, ensure_ascii=False),
        "sniffing": json.dumps(
            {"enabled": True, "destOverride": ["http", "tls", "quic"]},
            ensure_ascii=False,
        ),
    }


def insert_routing_rules(
    template: dict[str, Any],
    *,
    bridge_tag: str,
    proxy_inbound_tags: list[str],
    vless_inbound_tags: list[str],
) -> None:
    routing = template.setdefault("routing", {})
    routing.setdefault("domainStrategy", "AsIs")
    existing_rules = list(routing.get("rules") or [])

    # Remove prior rules managed by this skill targeting bridge_tag
    cleaned: list[dict[str, Any]] = []
    for rule in existing_rules:
        if rule.get("outboundTag") == bridge_tag and rule.get("inboundTag"):
            continue
        cleaned.append(rule)

    # Keep panel api / geoip:private / bittorrent safety rules ahead of exit routing
    insert_at = 0
    for idx, rule in enumerate(cleaned):
        out_tag = rule.get("outboundTag")
        in_tags = rule.get("inboundTag") or []
        ips = rule.get("ip") or []
        protos = rule.get("protocol") or []
        if (
            out_tag in {"api", "blocked"}
            or "api" in in_tags
            or "geoip:private" in ips
            or "bittorrent" in protos
        ):
            insert_at = idx + 1

    new_rules: list[dict[str, Any]] = []
    target_tags = sorted(set(proxy_inbound_tags + vless_inbound_tags))
    if target_tags:
        new_rules.append(
            {
                "type": "field",
                "inboundTag": target_tags,
                "outboundTag": bridge_tag,
            }
        )

    cleaned[insert_at:insert_at] = new_rules
    routing["rules"] = cleaned


def cmd_status(args: argparse.Namespace, env_path: Path) -> int:
    base_url = _env("PANEL_BASE_URL", "(unset)")
    print_card(
        title="ACTION: Inspect 3x-ui reverse bridge & proxy state",
        what="Read panel inbounds, Xray template, and Xray status.",
        transport=f"panel HTTP API via SSH tunnel -> {base_url}",
        endpoint="GET /panel/api/inbounds/list, POST /panel/api/xray/, GET /panel/api/xray/getXrayResult",
        credential=credential_summary(env_path),
        mode="READ-ONLY",
        rollback="none (read-only)",
    )
    client = XUIClient.from_env()
    if not client.token:
        client.login()

    inbounds = client.list_inbounds()
    template = client.get_xray_template()
    bridge = extract_existing_bridge(template)
    outbound_tags = [o.get("tag", "?") for o in (template.get("outbounds") or [])]

    print("\nPanel inbounds:")
    if not inbounds:
        print("  (none)")
    for ib in inbounds:
        tag = ib.get("tag") or f"inbound-{ib.get('port')}"
        print(
            f"  - id={ib.get('id')} tag={tag} proto={ib.get('protocol')} "
            f"port={ib.get('port')} enabled={ib.get('enable')} remark={ib.get('remark', '')!r}"
        )

    print(f"\nTemplate outbounds: {', '.join(outbound_tags) or '(none)'}")
    if bridge:
        b_clients = (bridge.get("settings") or {}).get("clients") or []
        rev_tag = ((b_clients[0].get("reverse") or {}).get("tag")) if b_clients else None
        print(
            f"Reverse bridge inbound: PRESENT (tag={BRIDGE_INBOUND_TAG}, "
            f"port={bridge.get('port')}, reverse.tag={rev_tag})"
        )
    else:
        print(f"Reverse bridge inbound: ABSENT ({BRIDGE_INBOUND_TAG})")

    try:
        res = client.xray_result()
        print(f"Xray result: {res or 'ok'}")
    except XUIError as exc:
        print(f"Xray result warning: {exc}")

    print("RESULT: OK")
    return 0


def cmd_configure(args: argparse.Namespace, env_path: Path) -> int:
    base_url = _env("PANEL_BASE_URL", "(unset)")
    bridge_port = args.bridge_port
    bridge_tag = args.bridge_tag
    sni = args.sni
    dest = args.dest
    socks_port = args.socks_port
    http_port = args.http_port
    proxy_user = _env("PROXY_USER")
    proxy_pass = _env("PROXY_PASS")
    vps_public_host = _env("VPS_PUBLIC_HOST")

    if args.mode in {"proxy", "both"}:
        if socks_port <= 0 and http_port <= 0:
            raise XUIError("At least one of --socks-port or --http-port must be > 0 in proxy/both mode.")
        if not proxy_user or not proxy_pass:
            raise XUIError(
                "PROXY_USER and PROXY_PASS must be set in ~/.config/glinet-exit/.env "
                "when creating SOCKS5/HTTP proxy inbounds."
            )

    client = XUIClient.from_env()
    if not client.token:
        client.login()

    inbounds = client.list_inbounds()
    current_template = client.get_xray_template()
    proposed_template = copy.deepcopy(current_template)

    existing_bridge = extract_existing_bridge(current_template)
    existing_clients = ((existing_bridge or {}).get("settings") or {}).get("clients") or []
    existing_reality = (
        ((existing_bridge or {}).get("streamSettings") or {}).get("realitySettings") or {}
    )

    reused_keys = False
    if existing_bridge and existing_clients and existing_reality.get("privateKey"):
        bridge_uuid = str(existing_clients[0].get("id"))
        private_key = str(existing_reality.get("privateKey"))
        public_key = _env("BRIDGE_PUBLIC_KEY")
        short_ids = existing_reality.get("shortIds") or []
        short_id = str(short_ids[0]) if short_ids else "a1b2c3d4"
        reused_keys = True
    else:
        bridge_uuid = _env("BRIDGE_UUID") or str(uuid.uuid4())
        short_id = _env("BRIDGE_SHORT_ID") or secrets.token_hex(4)
        private_key = ""
        public_key = ""

    # Plan which panel proxy inbounds need to be created
    proxy_inbounds_to_add: list[dict[str, Any]] = []
    proxy_inbound_tags: list[str] = []
    if args.mode in {"proxy", "both"}:
        if socks_port > 0:
            existing_socks = find_inbound(inbounds, protocol="socks", port=socks_port)
            if existing_socks:
                proxy_inbound_tags.append(
                    str(existing_socks.get("tag") or f"inbound-{socks_port}")
                )
            else:
                proxy_inbounds_to_add.append(
                    build_panel_proxy_inbound(
                        protocol="socks",
                        port=socks_port,
                        user=proxy_user,
                        password=proxy_pass,
                        remark="residential-exit-socks5",
                    )
                )
                proxy_inbound_tags.append(f"inbound-{socks_port}")
        if http_port > 0:
            existing_http = find_inbound(inbounds, protocol="http", port=http_port)
            if existing_http:
                proxy_inbound_tags.append(
                    str(existing_http.get("tag") or f"inbound-{http_port}")
                )
            else:
                proxy_inbounds_to_add.append(
                    build_panel_proxy_inbound(
                        protocol="http",
                        port=http_port,
                        user=proxy_user,
                        password=proxy_pass,
                        remark="residential-exit-http",
                    )
                )
                proxy_inbound_tags.append(f"inbound-{http_port}")

    vless_inbound_tags: list[str] = []
    if args.mode in {"replace-iproyal", "both"}:
        for ib in inbounds:
            if ib.get("protocol") == "vless" and ib.get("enable", True):
                tag = str(ib.get("tag") or f"inbound-{ib.get('port')}")
                if tag != BRIDGE_INBOUND_TAG:
                    vless_inbound_tags.append(tag)
        if not vless_inbound_tags:
            raise XUIError(
                "No enabled VLESS panel inbounds found to route in replace-iproyal mode."
            )

    # Compute deterministic plan id from current state + desired structural changes
    # (independent of freshly minted random Reality keys/UUIDs so dry-run -> execute matches)
    plan_material = {
        "action": "configure",
        "mode": args.mode,
        "bridge_port": bridge_port,
        "bridge_tag": bridge_tag,
        "sni": sni,
        "dest": dest,
        "socks_port": socks_port if args.mode in {"proxy", "both"} else 0,
        "http_port": http_port if args.mode in {"proxy", "both"} else 0,
        "proxy_inbounds_to_add": [
            {"protocol": p["protocol"], "port": p["port"]} for p in proxy_inbounds_to_add
        ],
        "target_inbound_tags": sorted(set(proxy_inbound_tags + vless_inbound_tags)),
        "current_template_sha": compute_plan_id(current_template),
    }
    plan_id = compute_plan_id(plan_material)

    changes: list[str] = []
    if reused_keys:
        changes.append(
            f"~ template inbound {BRIDGE_INBOUND_TAG}: port={bridge_port}, "
            f"VLESS+Reality (reusing existing UUID/keys), reverse.tag={bridge_tag}"
        )
    else:
        changes.append(
            f"+ template inbound {BRIDGE_INBOUND_TAG}: port={bridge_port}, "
            f"VLESS+Reality (new UUID & X25519 keys via panel API), sni={sni}, reverse.tag={bridge_tag}"
        )
    for pinb in proxy_inbounds_to_add:
        changes.append(
            f"+ panel inbound: {pinb['protocol']} port={pinb['port']} "
            f"auth=password user={proxy_user} pass={mask_secret(proxy_pass)}"
        )
    if args.mode in {"proxy", "both"} and not proxy_inbounds_to_add:
        changes.append(
            f"= panel proxy inbounds already present: {', '.join(proxy_inbound_tags)}"
        )
    changes.append(
        f"+ routing rule: inboundTag {sorted(set(proxy_inbound_tags + vless_inbound_tags))} "
        f"-> outboundTag {bridge_tag}"
    )
    changes.append(
        f"+ write bridge params (mode 600, no secrets printed): {args.config_dir / 'bridge-params.env'}"
    )

    snapshot_dir = args.config_dir / "snapshots"
    ts = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    snapshot_path = snapshot_dir / f"xray-template-{ts}.json"

    if not args.execute:
        print_card(
            title=f"ACTION: Configure 3x-ui reverse portal ({args.mode})",
            what="Add VLESS-Reality reverse listener and route selected traffic to GL-MT5000.",
            transport=f"panel HTTP API via SSH tunnel -> {base_url}",
            endpoint="POST /panel/api/inbounds/add, POST /panel/api/xray/update, POST /panel/api/server/restartXrayService",
            credential=credential_summary(env_path),
            mode="WRITE (DRY RUN)",
            rollback=f"python3 scripts/vps-configure-reverse.py rollback --snapshot {snapshot_dir}/<snapshot>.json",
            changes=changes,
            plan_id=plan_id,
            remaining=[
                f"re-run with --execute --plan {plan_id} after explicit approval",
                "open VPS firewall ports (bridge + proxy ports)",
                "run ./scripts/router-install-bridge.sh (dry run first)",
                "run ./scripts/verify-exit.sh",
            ],
        )
        return 0

    if not args.plan or args.plan != plan_id:
        raise XUIError(
            f"Plan id mismatch (got {args.plan!r}, expected {plan_id!r}). "
            "Panel state or arguments changed. Re-run dry run and get fresh approval."
        )

    # Snapshot current template BEFORE any write
    write_private_file(snapshot_path, json.dumps(current_template, indent=2) + "\n")

    if not reused_keys:
        cert = client.get_x25519()
        private_key = cert["privateKey"]
        public_key = cert["publicKey"]

    bridge_inbound = build_bridge_inbound(
        port=bridge_port,
        bridge_uuid=bridge_uuid,
        bridge_tag=bridge_tag,
        sni=sni,
        dest=dest,
        private_key=private_key,
        short_id=short_id,
    )
    upsert_template_inbound(proposed_template, bridge_inbound)

    # Add any missing panel proxy inbounds
    for pinb in proxy_inbounds_to_add:
        client.add_inbound(pinb)

    insert_routing_rules(
        proposed_template,
        bridge_tag=bridge_tag,
        proxy_inbound_tags=proxy_inbound_tags,
        vless_inbound_tags=vless_inbound_tags,
    )

    print_card(
        title=f"ACTION: Execute 3x-ui reverse portal ({args.mode})",
        what="Apply VLESS-Reality reverse listener, proxy inbounds, and routing rules.",
        transport=f"panel HTTP API via SSH tunnel -> {base_url}",
        endpoint="POST /panel/api/inbounds/add, POST /panel/api/xray/update, POST /panel/api/server/restartXrayService",
        credential=credential_summary(env_path),
        mode="WRITE (EXECUTE)",
        rollback=f"python3 scripts/vps-configure-reverse.py rollback --snapshot {snapshot_path}",
        changes=changes,
        plan_id=plan_id,
    )

    client.update_xray_template(proposed_template)
    client.restart_xray()
    try:
        res = client.xray_result()
    except XUIError as exc:
        res = f"warning: {exc}"

    # Persist bridge params for router-install-bridge.sh (mode 600, never printed)
    bridge_params_path = args.config_dir / "bridge-params.env"
    bridge_params_lines = [
        "# Generated by vps-configure-reverse.py (chmod 600). NEVER commit.",
        f"VPS_PUBLIC_HOST={vps_public_host}",
        f"BRIDGE_PORT={bridge_port}",
        f"BRIDGE_UUID={bridge_uuid}",
        f"BRIDGE_SHORT_ID={short_id}",
        f"REALITY_SNI={sni}",
        f"REALITY_PUBLIC_KEY={public_key}",
    ]
    write_private_file(bridge_params_path, "\n".join(bridge_params_lines) + "\n")

    print(f"\nRESULT: OK")
    print(f"Snapshot saved:      {snapshot_path}")
    print(f"Bridge params saved: {bridge_params_path} (mode 600)")
    if not public_key:
        print(
            "NOTE: Reused existing bridge Reality privateKey; set REALITY_PUBLIC_KEY in "
            f"{bridge_params_path} if not already populated."
        )
    print(f"Xray result:         {res or 'ok'}")
    return 0


def cmd_rollback(args: argparse.Namespace, env_path: Path) -> int:
    snapshot_path = Path(args.snapshot).expanduser()
    if not snapshot_path.is_file():
        raise XUIError(f"Snapshot file not found: {snapshot_path}")
    snapshot_template = json.loads(snapshot_path.read_text(encoding="utf-8"))
    if not isinstance(snapshot_template, dict) or "outbounds" not in snapshot_template:
        raise XUIError("Snapshot does not look like a valid Xray template JSON.")

    base_url = _env("PANEL_BASE_URL", "(unset)")
    client = XUIClient.from_env()
    if not client.token:
        client.login()

    current_template = client.get_xray_template()
    plan_id = compute_plan_id(
        {
            "action": "rollback",
            "snapshot": str(snapshot_path),
            "snapshot_sha": compute_plan_id(snapshot_template),
            "current_sha": compute_plan_id(current_template),
        }
    )

    changes = [
        f"restore Xray template from {snapshot_path}",
        "restart Xray service",
        "(note: any panel SOCKS/HTTP inbounds added via /inbounds/add remain in 3x-ui until disabled/deleted)",
    ]

    if not args.execute:
        print_card(
            title="ACTION: Rollback 3x-ui Xray template",
            what="Restore prior Xray template snapshot and restart Xray.",
            transport=f"panel HTTP API via SSH tunnel -> {base_url}",
            endpoint="POST /panel/api/xray/update, POST /panel/api/server/restartXrayService",
            credential=credential_summary(env_path),
            mode="WRITE (DRY RUN)",
            rollback="re-run configure if needed",
            changes=changes,
            plan_id=plan_id,
        )
        return 0

    if not args.plan or args.plan != plan_id:
        raise XUIError(
            f"Plan id mismatch (got {args.plan!r}, expected {plan_id!r}). Re-run dry run."
        )

    print_card(
        title="ACTION: Execute 3x-ui Xray template rollback",
        what="Restore prior Xray template snapshot and restart Xray.",
        transport=f"panel HTTP API via SSH tunnel -> {base_url}",
        endpoint="POST /panel/api/xray/update, POST /panel/api/server/restartXrayService",
        credential=credential_summary(env_path),
        mode="WRITE (EXECUTE)",
        rollback="re-run configure if needed",
        changes=changes,
        plan_id=plan_id,
    )
    client.update_xray_template(snapshot_template)
    client.restart_xray()
    print("\nRESULT: OK (template restored and Xray restarted)")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Strict card-protocol 3x-ui reverse proxy configurator for GL-MT5000."
    )
    parser.add_argument(
        "--env-file",
        default=os.environ.get("GLINET_EXIT_ENV", str(DEFAULT_ENV_FILE)),
        help="Path to env file (default: ~/.config/glinet-exit/.env).",
    )
    parser.add_argument(
        "--config-dir",
        default=str(DEFAULT_CONFIG_DIR),
        help="Directory for snapshots and bridge-params.env (default: ~/.config/glinet-exit).",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("status", help="Read-only inspection of 3x-ui reverse bridge & inbounds.")

    p_cfg = sub.add_parser("configure", help="Configure reverse bridge & routing (dry run by default).")
    p_cfg.add_argument(
        "--mode",
        choices=["proxy", "replace-iproyal", "both"],
        default="proxy",
        help="proxy: expose SOCKS/HTTP on VPS; replace-iproyal: route existing VLESS to home; both: both.",
    )
    p_cfg.add_argument("--bridge-port", type=int, default=None)
    p_cfg.add_argument("--bridge-tag", default=None)
    p_cfg.add_argument("--sni", default=None)
    p_cfg.add_argument("--dest", default=None)
    p_cfg.add_argument("--socks-port", type=int, default=None)
    p_cfg.add_argument("--http-port", type=int, default=None)
    p_cfg.add_argument("--execute", action="store_true", help="Apply changes (requires --plan).")
    p_cfg.add_argument("--plan", default="", help="Plan id printed by the dry run.")

    p_rb = sub.add_parser("rollback", help="Restore a saved Xray template snapshot (dry run by default).")
    p_rb.add_argument("--snapshot", required=True, help="Path to snapshot JSON file.")
    p_rb.add_argument("--execute", action="store_true", help="Apply rollback (requires --plan).")
    p_rb.add_argument("--plan", default="", help="Plan id printed by the dry run.")

    return parser


def main(argv: Optional[list[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    env_path = Path(args.env_file).expanduser()
    args.config_dir = Path(args.config_dir).expanduser()
    load_env_file(env_path)

    if args.command == "configure":
        if args.bridge_port is None:
            args.bridge_port = _env_int("BRIDGE_PORT", 8443)
        if args.bridge_tag is None:
            args.bridge_tag = _env("BRIDGE_TAG", "home-exit") or "home-exit"
        if args.sni is None:
            args.sni = _env("REALITY_SNI", "www.cloudflare.com") or "www.cloudflare.com"
        if args.dest is None:
            args.dest = _env("REALITY_DEST", f"{args.sni}:443") or f"{args.sni}:443"
        if args.socks_port is None:
            args.socks_port = _env_int("SOCKS_PORT", 1080)
        if args.http_port is None:
            args.http_port = _env_int("HTTP_PORT", 8080)
        return cmd_configure(args, env_path)
    if args.command == "status":
        return cmd_status(args, env_path)
    if args.command == "rollback":
        return cmd_rollback(args, env_path)
    return 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except XUIError as exc:
        print(f"RESULT: FAILED\nerror: {exc}", file=sys.stderr)
        raise SystemExit(1) from exc
