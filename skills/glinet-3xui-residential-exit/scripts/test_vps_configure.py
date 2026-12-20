#!/usr/bin/env python3
"""Mock-panel test suite for vps-configure-reverse.py (stdlib unittest only)."""

from __future__ import annotations

import http.server
import io
import json
import os
import re
import socketserver
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse
from pathlib import Path
from typing import Any

SCRIPT = Path(__file__).resolve().parent / "vps-configure-reverse.py"


class Mock3xUIState:
    def __init__(self) -> None:
        self.inbounds: list[dict[str, Any]] = [
            {
                "id": 1,
                "tag": "inbound-443",
                "protocol": "vless",
                "port": 443,
                "enable": True,
                "remark": "vless-reality",
            }
        ]
        self.template: dict[str, Any] = {
            "inbounds": [],
            "outbounds": [
                {"tag": "direct", "protocol": "freedom"},
                {"tag": "blocked", "protocol": "blackhole"},
            ],
            "routing": {
                "domainStrategy": "AsIs",
                "rules": [
                    {"type": "field", "inboundTag": ["api"], "outboundTag": "api"},
                    {"type": "field", "ip": ["geoip:private"], "outboundTag": "blocked"},
                    {"type": "field", "protocol": ["bittorrent"], "outboundTag": "blocked"},
                ],
            },
        }
        self.restarts = 0


def make_handler(state: Mock3xUIState):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def _send(self, payload: dict[str, Any], code: int = 200) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _check_auth(self) -> bool:
            if self.headers.get("Authorization") != "Bearer test-token-secret":
                self._send({"success": False, "msg": "unauthorized"}, code=401)
                return False
            return True

        def do_GET(self) -> None:
            if not self._check_auth():
                return
            if self.path.endswith("/panel/api/inbounds/list"):
                self._send({"success": True, "obj": state.inbounds})
            elif self.path.endswith("/panel/api/server/getNewX25519Cert"):
                self._send(
                    {
                        "success": True,
                        "obj": {
                            "privateKey": "MOCK_PRIVATE_KEY_SECRET_1234",
                            "publicKey": "MOCK_PUBLIC_KEY_5678",
                        },
                    }
                )
            elif self.path.endswith("/panel/api/xray/getXrayResult"):
                self._send({"success": True, "obj": "running"})
            else:
                self._send({"success": False, "msg": f"unknown GET {self.path}"}, code=404)

        def do_POST(self) -> None:
            if not self._check_auth():
                return
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length).decode("utf-8") if length else ""
            if self.path.endswith("/panel/api/xray/"):
                self._send(
                    {
                        "success": True,
                        "obj": json.dumps({"xraySetting": state.template}),
                    }
                )
            elif self.path.endswith("/panel/api/xray/update"):
                parsed = urllib.parse.parse_qs(body)
                state.template = json.loads(parsed["xraySetting"][0])
                self._send({"success": True, "obj": None})
            elif self.path.endswith("/panel/api/inbounds/add"):
                item = json.loads(body)
                item["id"] = len(state.inbounds) + 1
                item["tag"] = f"inbound-{item['port']}"
                state.inbounds.append(item)
                self._send({"success": True, "obj": item})
            elif self.path.endswith("/panel/api/server/restartXrayService"):
                state.restarts += 1
                self._send({"success": True, "obj": None})
            else:
                self._send({"success": False, "msg": f"unknown POST {self.path}"}, code=404)

    return Handler


class TestVPSConfigureReverse(unittest.TestCase):
    def setUp(self) -> None:
        self.state = Mock3xUIState()
        self.server = socketserver.TCPServer(("127.0.0.1", 0), make_handler(self.state))
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.tmpdir = tempfile.TemporaryDirectory()
        self.cfg_dir = Path(self.tmpdir.name)
        self.env_file = self.cfg_dir / ".env"
        self.env_file.write_text(
            "\n".join(
                [
                    f"PANEL_BASE_URL=http://127.0.0.1:{self.port}/panelpath",
                    "XUI_API_TOKEN=test-token-secret",
                    "VPS_PUBLIC_HOST=203.0.113.10",
                    "PROXY_USER=alice",
                    "PROXY_PASS=super-secret-pass-99",
                    "SOCKS_PORT=1080",
                    "HTTP_PORT=8080",
                    "BRIDGE_PORT=8443",
                ]
            )
            + "\n",
            encoding="utf-8",
        )

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.tmpdir.cleanup()

    def _run(self, *cli_args: str) -> subprocess.CompletedProcess[str]:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("PANEL_", "XUI_", "PROXY_", "BRIDGE_", "SOCKS_", "HTTP_", "VPS_", "REALITY_"))}
        return subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "--env-file",
                str(self.env_file),
                "--config-dir",
                str(self.cfg_dir),
                *cli_args,
            ],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_status_read_only(self) -> None:
        proc = self._run("status")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("Mode:         READ-ONLY", proc.stdout)
        self.assertIn("Reverse bridge inbound: ABSENT", proc.stdout)
        self.assertNotIn("test-token-secret", proc.stdout)

    def test_dry_run_plan_mismatch_execute_and_rollback(self) -> None:
        # 1. Dry run
        dry = self._run("configure", "--mode", "both")
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertIn("Mode:         WRITE (DRY RUN)", dry.stdout)
        self.assertNotIn("super-secret-pass-99", dry.stdout)
        self.assertNotIn("test-token-secret", dry.stdout)
        # No mutation on dry run
        self.assertEqual(len(self.state.inbounds), 1)
        self.assertEqual(self.state.restarts, 0)

        match = re.search(r"Plan id:\s+([0-9a-f]{12})", dry.stdout)
        self.assertIsNotNone(match, dry.stdout)
        plan_id = match.group(1)

        # 2. Wrong plan id is refused
        bad = self._run("configure", "--mode", "both", "--execute", "--plan", "000000000000")
        self.assertNotEqual(bad.returncode, 0)
        self.assertIn("Plan id mismatch", bad.stderr)
        self.assertEqual(self.state.restarts, 0)

        # 3. Execute with valid plan id
        exe = self._run("configure", "--mode", "both", "--execute", "--plan", plan_id)
        self.assertEqual(exe.returncode, 0, exe.stderr)
        self.assertIn("RESULT: OK", exe.stdout)
        self.assertNotIn("MOCK_PRIVATE_KEY_SECRET_1234", exe.stdout)
        self.assertNotIn("super-secret-pass-99", exe.stdout)
        self.assertEqual(self.state.restarts, 1)

        # Verify panel inbounds & reverse template
        protos = {(i["protocol"], i["port"]) for i in self.state.inbounds}
        self.assertIn(("socks", 1080), protos)
        self.assertIn(("http", 8080), protos)

        bridge_in = [i for i in self.state.template["inbounds"] if i["tag"] == "vless-bridge-in"]
        self.assertEqual(len(bridge_in), 1)
        self.assertEqual(bridge_in[0]["settings"]["clients"][0]["reverse"]["tag"], "home-exit")

        rules = self.state.template["routing"]["rules"]
        exit_rules = [r for r in rules if r.get("outboundTag") == "home-exit"]
        self.assertEqual(len(exit_rules), 1)
        self.assertEqual(
            exit_rules[0]["inboundTag"], ["inbound-1080", "inbound-443", "inbound-8080"]
        )

        # Verify bridge-params.env exists with mode 600
        params_file = self.cfg_dir / "bridge-params.env"
        self.assertTrue(params_file.is_file())
        self.assertEqual(params_file.stat().st_mode & 0o777, 0o600)
        params_text = params_file.read_text(encoding="utf-8")
        self.assertIn("REALITY_PUBLIC_KEY=MOCK_PUBLIC_KEY_5678", params_text)

        # 4. Rollback dry run + execute
        snapshots = list((self.cfg_dir / "snapshots").glob("xray-template-*.json"))
        self.assertEqual(len(snapshots), 1)
        rb_dry = self._run("rollback", "--snapshot", str(snapshots[0]))
        self.assertEqual(rb_dry.returncode, 0, rb_dry.stderr)
        rb_match = re.search(r"Plan id:\s+([0-9a-f]{12})", rb_dry.stdout)
        self.assertIsNotNone(rb_match)

        rb_exe = self._run(
            "rollback", "--snapshot", str(snapshots[0]), "--execute", "--plan", rb_match.group(1)
        )
        self.assertEqual(rb_exe.returncode, 0, rb_exe.stderr)
        self.assertEqual(self.state.template["inbounds"], [])
        self.assertEqual(self.state.restarts, 2)


if __name__ == "__main__":
    unittest.main()
