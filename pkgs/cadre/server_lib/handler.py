"""HTTP request handler for Cadre Web static SPA, status API, and loopback chat proxy."""

import http.client
import json
import mimetypes
import os
import time
import urllib.parse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler

from .cache import StatusCache
from .http_client import (
    CSP_POLICY,
    LOOPBACK_HOSTS,
    MAX_CHAT_BODY_BYTES,
    http_post_json,
)


def make_handler(
    static_root: str,
    status_cache: StatusCache,
    mesh_ep: tuple[str, int],
    ollama_ep: tuple[str, int],
    bind_host: str,
    bind_port: int,
    allow_remote_origin: bool,
):
    real_root = os.path.realpath(static_root)
    loopback_bound = bind_host in LOOPBACK_HOSTS and not allow_remote_origin

    def _origin_allowed(origin_header: str, host_header: str) -> bool:
        parsed_origin = urllib.parse.urlparse(origin_header)
        if parsed_origin.scheme not in ("http", "https") or not parsed_origin.netloc:
            return False
        if (
            parsed_origin.path not in ("", "/")
            or parsed_origin.params
            or parsed_origin.query
            or parsed_origin.fragment
        ):
            return False
        req_host = host_header.strip().lower()
        if not req_host or parsed_origin.netloc.lower() != req_host:
            return False
        if loopback_bound:
            default_port = 443 if parsed_origin.scheme == "https" else 80
            try:
                origin_port = parsed_origin.port or default_port
            except ValueError:
                return False
            if (
                parsed_origin.hostname or ""
            ).lower() not in LOOPBACK_HOSTS or origin_port != bind_port:
                return False
        return True

    class CadreHandler(BaseHTTPRequestHandler):
        server_version = "cadre-web/0.1"

        def log_message(self, fmt: str, *args) -> None:
            return

        def _send_security_headers(self, cache_control: str = "no-cache") -> None:
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Content-Security-Policy", CSP_POLICY)
            self.send_header("Cache-Control", cache_control)

        def _send_json(self, status: int, obj: dict, head_only: bool = False) -> None:
            raw = json.dumps(obj).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self._send_security_headers("no-store")
            self.end_headers()
            if not head_only:
                self.wfile.write(raw)

        def do_HEAD(self) -> None:
            self._handle_get(head_only=True)

        def do_GET(self) -> None:
            self._handle_get(head_only=False)

        def _handle_get(self, head_only: bool) -> None:
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path

            if path == "/health":
                self._send_json(HTTPStatus.OK, {"status": "ok"}, head_only=head_only)
                return

            if path == "/api/status":
                refresh = urllib.parse.parse_qs(parsed.query).get("refresh") == ["1"]
                self._send_json(
                    HTTPStatus.OK, status_cache.get(force=refresh), head_only=head_only
                )
                return

            rel = urllib.parse.unquote(path).lstrip("/")
            if "\x00" in rel:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "invalid path"}, head_only=head_only
                )
                return
            candidate = os.path.realpath(os.path.join(real_root, rel or "index.html"))
            if candidate != real_root and not candidate.startswith(real_root + os.sep):
                self._send_json(
                    HTTPStatus.FORBIDDEN, {"error": "forbidden"}, head_only=head_only
                )
                return

            if os.path.isdir(candidate):
                candidate = os.path.realpath(os.path.join(candidate, "index.html"))
                if candidate != real_root and not candidate.startswith(
                    real_root + os.sep
                ):
                    self._send_json(
                        HTTPStatus.FORBIDDEN, {"error": "forbidden"}, head_only=head_only
                    )
                    return

            rel_candidate = os.path.relpath(candidate, real_root).replace(os.sep, "/")
            is_immutable = rel_candidate.startswith("_app/immutable/")

            used_fallback = False
            if not os.path.isfile(candidate):
                # SPA fallback applies only to extensionless client routes, never missing static assets.
                last_seg = path.rsplit("/", 1)[-1]
                if (
                    "." not in last_seg
                    and not path.startswith("/api/")
                    and not is_immutable
                ):
                    for fallback_name in ("200.html", "index.html"):
                        fb = os.path.realpath(os.path.join(real_root, fallback_name))
                        if fb.startswith(real_root + os.sep) and os.path.isfile(fb):
                            candidate = fb
                            used_fallback = True
                            break
                if not os.path.isfile(candidate):
                    self._send_json(
                        HTTPStatus.NOT_FOUND,
                        {"error": "not found"},
                        head_only=head_only,
                    )
                    return

            ctype, _ = mimetypes.guess_type(candidate)
            ctype = ctype or "application/octet-stream"
            if ctype.startswith(
                ("text/", "application/javascript", "application/json", "image/svg+xml")
            ):
                ctype = f"{ctype}; charset=utf-8"

            cache_ctl = (
                "public, max-age=31536000, immutable"
                if not used_fallback and is_immutable
                else "no-cache"
            )
            try:
                with open(candidate, "rb") as f:
                    body = f.read()
            except OSError:
                self._send_json(
                    HTTPStatus.INTERNAL_SERVER_ERROR,
                    {"error": "read error"},
                    head_only=head_only,
                )
                return

            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self._send_security_headers(cache_ctl)
            self.end_headers()
            if not head_only:
                self.wfile.write(body)

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path != "/api/chat":
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})
                return

            if not status_cache.chat_enabled:
                self._send_json(
                    HTTPStatus.FORBIDDEN,
                    {
                        "error": (
                            "Chat proxy is disabled on non-loopback listeners. "
                            "Run 'cadre web' locally or enable services.cadre.web.enableChatProxy."
                        )
                    },
                )
                return

            ctype = (
                (self.headers.get("Content-Type") or "")
                .split(";", 1)[0]
                .strip()
                .lower()
            )
            if ctype != "application/json":
                self._send_json(
                    HTTPStatus.UNSUPPORTED_MEDIA_TYPE,
                    {"error": "Content-Type must be application/json"},
                )
                return

            sec_site = (self.headers.get("Sec-Fetch-Site") or "").strip().lower()
            if sec_site and sec_site not in ("same-origin", "none"):
                self._send_json(
                    HTTPStatus.FORBIDDEN,
                    {"error": "Cross-origin chat request rejected"},
                )
                return

            origin = (self.headers.get("Origin") or "").strip()
            if origin and not _origin_allowed(origin, self.headers.get("Host") or ""):
                self._send_json(
                    HTTPStatus.FORBIDDEN,
                    {"error": "Cross-origin chat request rejected"},
                )
                return

            try:
                length = int(self.headers.get("Content-Length") or "0")
            except ValueError:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "invalid Content-Length"}
                )
                return

            if length <= 0 or length > MAX_CHAT_BODY_BYTES:
                self._send_json(
                    HTTPStatus.REQUEST_ENTITY_TOO_LARGE,
                    {"error": "request body out of bounds"},
                )
                return

            try:
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid JSON body"})
                return

            if not isinstance(payload, dict):
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "JSON object required"}
                )
                return

            raw_msgs = payload.get("messages")
            if not isinstance(raw_msgs, list) or not raw_msgs:
                self._send_json(
                    HTTPStatus.BAD_REQUEST,
                    {"error": "non-empty messages list required"},
                )
                return

            clean_msgs = []
            for m in raw_msgs[-32:]:
                if not isinstance(m, dict):
                    continue
                role = m.get("role")
                content = m.get("content")
                if (
                    role in ("system", "user", "assistant")
                    and isinstance(content, str)
                    and content.strip()
                ):
                    clean_msgs.append({"role": role, "content": content[:32_768]})

            if not clean_msgs:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "no valid chat messages"}
                )
                return

            status = status_cache.get()
            req_backend = payload.get("backend")
            if req_backend not in ("mesh", "ollama"):
                req_backend = (
                    status["activeBackend"]
                    if status["activeBackend"] in ("mesh", "ollama")
                    else (
                        "ollama" if status["configuredBackend"] == "ollama" else "mesh"
                    )
                )

            model = payload.get("model")
            if not isinstance(model, str) or not model.strip():
                if req_backend == status["activeBackend"]:
                    model = status["defaultModel"]
                else:
                    matching = next(
                        (
                            str(n["activeModel"])
                            for n in status["nodes"]
                            if n.get("backend") == req_backend
                            and n.get("activeModel")
                            and n["activeModel"] != "idle"
                        ),
                        "",
                    )
                    if matching:
                        model = matching
                    else:
                        served_first = next(
                            (
                                str(n["models"][0])
                                for n in status["nodes"]
                                if n.get("backend") == req_backend and n.get("models")
                            ),
                            "",
                        )
                        if served_first:
                            model = served_first
                        elif (
                            status.get("configuredModel")
                            and status["configuredBackend"] == req_backend
                        ):
                            model = status["configuredModel"]
                        else:
                            model = (
                                "qwen2.5-coder"
                                if req_backend == "ollama"
                                else "Qwen3-8B-Q4_K_M"
                            )

            upstream_ep = ollama_ep if req_backend == "ollama" else mesh_ep
            started = time.monotonic()
            try:
                code, resp_payload = http_post_json(
                    upstream_ep,
                    "/v1/chat/completions",
                    {"model": model, "messages": clean_msgs, "stream": False},
                )
            except (OSError, ValueError, http.client.HTTPException) as exc:
                self._send_json(
                    HTTPStatus.SERVICE_UNAVAILABLE,
                    {
                        "error": f"Local {req_backend} backend is unreachable ({exc}). Start it with 'cadre serve'."
                    },
                )
                return

            if code != 200 or not isinstance(resp_payload, dict):
                self._send_json(
                    HTTPStatus.BAD_GATEWAY,
                    {"error": f"Upstream {req_backend} HTTP {code}: {resp_payload}"},
                )
                return

            choices = resp_payload.get("choices")
            first_choice = (
                choices[0] if isinstance(choices, list) and choices else None
            )
            first_msg = (
                first_choice.get("message") if isinstance(first_choice, dict) else None
            )
            if not isinstance(first_msg, dict):
                self._send_json(
                    HTTPStatus.BAD_GATEWAY,
                    {"error": f"Upstream {req_backend} returned malformed completion"},
                )
                return
            reply = str(first_msg.get("content") or "").strip()
            used_model = str(resp_payload.get("model") or model)
            latency_ms = max(1, round((time.monotonic() - started) * 1000))
            self._send_json(
                HTTPStatus.OK,
                {
                    "reply": reply,
                    "model": used_model,
                    "backend": req_backend,
                    "latencyMs": latency_ms,
                },
            )

    return CadreHandler


