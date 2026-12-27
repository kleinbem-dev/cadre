#!/usr/bin/env python3
"""Lightweight static SPA + local-inference telemetry server for Cadre Web."""

import argparse
import os
import signal
import sys
import threading

# Ensure sibling server_lib is importable when invoked directly or via symlink.
_HERE = os.path.dirname(os.path.realpath(__file__))
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)

from server_lib.agents import (  # noqa: E402
    _resolve_agents_path,
    load_configured_agents,
    probe_harnesses,
    scan_goose_extensions,
)
from server_lib.cache import StatusCache  # noqa: E402
from server_lib.handler import make_handler  # noqa: E402
from server_lib.http_client import (  # noqa: E402
    ACP_HARNESSES,
    CSP_POLICY,
    LOOPBACK_HOSTS,
    MAX_CHAT_BODY_BYTES,
    STATUS_CACHE_TTL_SEC,
    DualStackHTTPServer,
    _pick_model,
    http_get_json,
    http_post_json,
    parse_loopback_endpoint,
    resolve_address_family,
)

__all__ = [
    "ACP_HARNESSES",
    "CSP_POLICY",
    "LOOPBACK_HOSTS",
    "MAX_CHAT_BODY_BYTES",
    "STATUS_CACHE_TTL_SEC",
    "DualStackHTTPServer",
    "StatusCache",
    "_pick_model",
    "_resolve_agents_path",
    "http_get_json",
    "http_post_json",
    "load_configured_agents",
    "main",
    "make_handler",
    "parse_loopback_endpoint",
    "probe_harnesses",
    "resolve_address_family",
    "scan_goose_extensions",
]


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Cadre Web static SPA and local telemetry server"
    )
    parser.add_argument("--host", default=os.environ.get("CADRE_WEB_HOST", "127.0.0.1"))
    parser.add_argument(
        "--port", type=int, default=int(os.environ.get("CADRE_WEB_PORT", "8384"))
    )
    parser.add_argument("--static-dir", required=True)
    parser.add_argument("--backend", choices=("auto", "mesh", "ollama"), default="auto")
    parser.add_argument("--default-model", default="")
    parser.add_argument(
        "--agents-file", default=os.environ.get("CADRE_AGENTS_FILE", "")
    )
    parser.add_argument("--mesh-url", default="http://127.0.0.1:9337")
    parser.add_argument("--ollama-url", default="http://127.0.0.1:11434")
    parser.add_argument("--enable-chat-proxy", action="store_true")
    args = parser.parse_args()

    if not (1 <= args.port <= 65535):
        print(f"Invalid port: {args.port}", file=sys.stderr)
        return 2
    if not os.path.isdir(args.static_dir):
        print(f"Static assets directory not found: {args.static_dir}", file=sys.stderr)
        return 1

    try:
        mesh_ep = parse_loopback_endpoint(args.mesh_url, "--mesh-url")
        ollama_ep = parse_loopback_endpoint(args.ollama_url, "--ollama-url")
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        return 2

    chat_enabled = args.enable_chat_proxy or (args.host in LOOPBACK_HOSTS)
    status_cache = StatusCache(
        configured_backend=args.backend,
        default_model=args.default_model,
        mesh_ep=mesh_ep,
        ollama_ep=ollama_ep,
        chat_enabled=chat_enabled,
        agents_file=args.agents_file,
    )
    handler = make_handler(
        args.static_dir,
        status_cache,
        mesh_ep,
        ollama_ep,
        bind_host=args.host,
        bind_port=args.port,
        allow_remote_origin=args.enable_chat_proxy,
    )

    httpd = DualStackHTTPServer((args.host, args.port), handler)

    def _stop(_signum: int, _frame) -> None:
        threading.Thread(target=httpd.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    try:
        httpd.serve_forever()
    finally:
        httpd.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
