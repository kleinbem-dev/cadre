"""Loopback HTTP client helpers, constants, and dual-stack server for Cadre Web."""

import http.client
import json
import socket
import time
import urllib.parse
from http.server import ThreadingHTTPServer

MAX_CHAT_BODY_BYTES = 262_144
STATUS_CACHE_TTL_SEC = 2.0
LOOPBACK_HOSTS = {"127.0.0.1", "::1", "localhost"}
ACP_HARNESSES = ("goose", "buzz-agent", "pi-acp", "amp-acp", "codex-acp", "claude-agent-acp")

CSP_POLICY = (
    "default-src 'self'; "
    "script-src 'self' 'unsafe-inline'; "
    "style-src 'self' 'unsafe-inline'; "
    "img-src 'self' data:; "
    "font-src 'self' data:; "
    "connect-src 'self'; "
    "object-src 'none'; "
    "base-uri 'self'; "
    "frame-ancestors 'none'"
)


def parse_loopback_endpoint(raw: str, flag: str) -> tuple[str, int]:
    parsed = urllib.parse.urlparse(raw)
    host = parsed.hostname or ""
    port = parsed.port or 0
    if (
        parsed.scheme != "http"
        or host not in LOOPBACK_HOSTS
        or not (1 <= port <= 65535)
    ):
        raise ValueError(
            f"{flag} must be an http:// loopback URL with an explicit port, got: {raw!r}"
        )
    return host, port


def http_get_json(
    endpoint: tuple[str, int], path: str, timeout: float = 1.5
) -> tuple[dict | None, int]:
    start = time.monotonic()
    conn = http.client.HTTPConnection(endpoint[0], endpoint[1], timeout=timeout)
    try:
        conn.request("GET", path, headers={"Accept": "application/json"})
        resp = conn.getresponse()
        raw = resp.read(1_048_576)
        if resp.status != 200:
            return None, 0
        data = json.loads(raw.decode("utf-8"))
        latency_ms = max(1, round((time.monotonic() - start) * 1000))
        return (data if isinstance(data, dict) else None), latency_ms
    except (OSError, ValueError, http.client.HTTPException):
        return None, 0
    finally:
        conn.close()


def http_post_json(
    endpoint: tuple[str, int], path: str, body: dict, timeout: float = 120.0
) -> tuple[int, dict | str]:
    encoded = json.dumps(body).encode("utf-8")
    conn = http.client.HTTPConnection(endpoint[0], endpoint[1], timeout=timeout)
    try:
        conn.request(
            "POST",
            path,
            body=encoded,
            headers={"Content-Type": "application/json", "Accept": "application/json"},
        )
        resp = conn.getresponse()
        raw = resp.read(2_097_152)
        if resp.status != 200:
            return resp.status, raw[:4096].decode("utf-8", errors="replace")
        parsed = json.loads(raw.decode("utf-8"))
        return 200, (parsed if isinstance(parsed, dict) else {})
    finally:
        conn.close()


def _pick_model(models: list[str], default_model: str, fallback: str) -> str:
    if default_model and default_model in models:
        return default_model
    if models:
        return models[0]
    return default_model or fallback



def resolve_address_family(host: str, port: int) -> socket.AddressFamily:
    try:
        infos = socket.getaddrinfo(
            host, port, socket.AF_UNSPEC, socket.SOCK_STREAM, 0, socket.AI_PASSIVE
        )
        if infos:
            return infos[0][0]
    except socket.gaierror:
        pass
    return socket.AF_INET6 if ":" in host else socket.AF_INET


class DualStackHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True

    def __init__(self, server_address: tuple[str, int], handler_cls):
        self.address_family = resolve_address_family(
            server_address[0], server_address[1]
        )
        super().__init__(server_address, handler_cls)


