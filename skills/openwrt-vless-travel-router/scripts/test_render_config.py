#!/usr/bin/env python3
"""Unit tests for render-singbox-config.py (stdlib unittest only)."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "render-singbox-config.py"


class TestRenderSingboxConfig(unittest.TestCase):
    def _run(self, env_text: str, *args: str) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / ".env"
            env_file.write_text(env_text, encoding="utf-8")
            clean_env = {
                k: v
                for k, v in os.environ.items()
                if not k.startswith(("VLESS_", "TUNNEL_", "LAN_", "OPENWRT_"))
            }
            return subprocess.run(
                [sys.executable, str(SCRIPT), "--env-file", str(env_file), *args],
                env=clean_env,
                capture_output=True,
                text=True,
                check=False,
            )

    def test_vless_url_rendering_and_redaction(self) -> None:
        env_text = (
            "VLESS_URL=vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443"
            "?encryption=none&flow=xtls-rprx-vision&security=reality"
            "&sni=www.microsoft.com&fp=chrome&pbk=PUBLICKEY1234567890&sid=a1b2c3d4#test\n"
            "LAN_CIDR=192.168.1.0/24\n"
        )
        raw = self._run(env_text)
        self.assertEqual(raw.returncode, 0, raw.stderr)
        cfg = json.loads(raw.stdout)
        out = cfg["outbounds"][0]
        self.assertEqual(out["type"], "vless")
        self.assertEqual(out["server"], "203.0.113.10")
        self.assertEqual(out["server_port"], 443)
        self.assertEqual(out["uuid"], "11111111-2222-3333-4444-555555555555")
        self.assertEqual(out["tls"]["server_name"], "www.microsoft.com")
        self.assertEqual(out["tls"]["reality"]["public_key"], "PUBLICKEY1234567890")
        self.assertEqual(out["tls"]["reality"]["short_id"], "a1b2c3d4")
        self.assertEqual(cfg["inbounds"][0]["interface_name"], "tun0")
        self.assertEqual(cfg["dns"]["strategy"], "ipv4_only")

        redacted = self._run(env_text, "--redact")
        self.assertEqual(redacted.returncode, 0, redacted.stderr)
        self.assertNotIn("11111111-2222-3333-4444-555555555555", redacted.stdout)
        self.assertNotIn("PUBLICKEY1234567890", redacted.stdout)
        self.assertNotIn("a1b2c3d4", redacted.stdout)

    def test_missing_fields_fails_cleanly(self) -> None:
        res = self._run("VLESS_HOST=203.0.113.10\n")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("Missing required VLESS parameter", res.stderr)


if __name__ == "__main__":
    unittest.main()
