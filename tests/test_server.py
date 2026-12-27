"""Unit tests for Cadre Web server modules (loopback validation, agents, cache, HTTP handler)."""

import http.client
import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "pkgs" / "cadre"))

from server_lib.agents import load_configured_agents, scan_goose_extensions
from server_lib.cache import StatusCache
from server_lib.handler import make_handler
from server_lib.http_client import (
    DualStackHTTPServer,
    _pick_model,
    parse_loopback_endpoint,
)


class CadreServerUnitTests(unittest.TestCase):
    def test_parse_loopback_endpoint_accepts_loopback_and_rejects_remote(self) -> None:
        self.assertEqual(
            parse_loopback_endpoint("http://127.0.0.1:9337", "--mesh-url"),
            ("127.0.0.1", 9337),
        )
        self.assertEqual(
            parse_loopback_endpoint("http://[::1]:11434", "--ollama-url"),
            ("::1", 11434),
        )
        for bad in (
            "https://127.0.0.1:9337",
            "http://example.com:9337",
            "http://127.0.0.1",
            "http://0.0.0.0:9337",
            "javascript:alert(1)",
        ):
            with self.assertRaises(ValueError):
                parse_loopback_endpoint(bad, "--mesh-url")

    def test_pick_model_prefers_configured_when_available(self) -> None:
        self.assertEqual(_pick_model(["a", "b"], "b", "fallback"), "b")
        self.assertEqual(_pick_model(["a", "b"], "missing", "fallback"), "a")
        self.assertEqual(_pick_model([], "configured", "fallback"), "configured")
        self.assertEqual(_pick_model([], "", "fallback"), "fallback")

    def test_load_configured_agents_normalizes_and_skips_invalid(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "agents.json"
            p.write_text(
                json.dumps(
                    [
                        {
                            "id": "arch",
                            "name": "Arch",
                            "handle": "@arch",
                            "backend": "mesh",
                            "model": "qwen3",
                        },
                        "not-a-dict",
                        {"id": "", "name": "MissingId"},
                    ]
                ),
                encoding="utf-8",
            )
            agents = load_configured_agents(str(p))
            self.assertEqual(len(agents), 1)
            self.assertEqual(agents[0]["id"], "arch")
            self.assertEqual(agents[0]["backend"], "mesh")

    def test_scan_goose_extensions_parses_yaml_block(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp) / "config.yaml"
            cfg.write_text(
                "extensions:\n"
                "  developer:\n"
                "    name: Developer\n"
                "    type: builtin\n"
                "    enabled: true\n"
                "  disabled_ext:\n"
                "    type: stdio\n"
                "    enabled: false\n",
                encoding="utf-8",
            )
            exts = scan_goose_extensions(str(cfg))
            by_id = {e["id"]: e for e in exts}
            self.assertIn("developer", by_id)
            self.assertTrue(by_id["developer"]["enabled"])
            self.assertIn("disabled_ext", by_id)
            self.assertFalse(by_id["disabled_ext"]["enabled"])

    def test_handler_blocks_traversal_and_cross_origin_chat(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            web_root = Path(tmp) / "web"
            web_root.mkdir()
            (web_root / "index.html").write_text("<!doctype html><h1>ok</h1>", encoding="utf-8")
            secret = Path(tmp) / "secret.txt"
            secret.write_text("top-secret", encoding="utf-8")

            cache = StatusCache(
                configured_backend="auto",
                default_model="",
                mesh_ep=("127.0.0.1", 1),
                ollama_ep=("127.0.0.1", 1),
                chat_enabled=True,
                agents_file="",
            )
            handler = make_handler(
                str(web_root),
                cache,
                ("127.0.0.1", 1),
                ("127.0.0.1", 1),
                bind_host="127.0.0.1",
                bind_port=0,
                allow_remote_origin=False,
            )
            httpd = DualStackHTTPServer(("127.0.0.1", 0), handler)
            port = httpd.server_address[1]
            t = threading.Thread(target=httpd.serve_forever, daemon=True)
            t.start()
            try:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                # Static root serves index.html with CSP header
                conn.request("GET", "/")
                r = conn.getresponse()
                body = r.read().decode("utf-8")
                self.assertEqual(r.status, 200)
                self.assertIn("<h1>ok</h1>", body)
                self.assertIn("frame-ancestors 'none'", r.getheader("Content-Security-Policy", ""))

                # Path traversal must not escape web_root
                conn.request("GET", "/../secret.txt")
                r = conn.getresponse()
                body = r.read().decode("utf-8")
                self.assertNotIn("top-secret", body)

                # Cross-origin POST /api/chat must be rejected with 403
                conn.request(
                    "POST",
                    "/api/chat",
                    body=json.dumps({"message": "hi"}).encode("utf-8"),
                    headers={
                        "Content-Type": "application/json",
                        "Origin": "https://evil.example",
                    },
                )
                r = conn.getresponse()
                r.read()
                self.assertEqual(r.status, 403)
                conn.close()
            finally:
                httpd.shutdown()
                httpd.server_close()


if __name__ == "__main__":
    unittest.main()
