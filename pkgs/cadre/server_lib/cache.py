"""TTL-cached local inference status probe across MeshLLM and Ollama."""

import socket
import threading
import time

from .agents import load_configured_agents, probe_harnesses, scan_goose_extensions
from .http_client import STATUS_CACHE_TTL_SEC, _pick_model, http_get_json


class StatusCache:
    def __init__(
        self,
        configured_backend: str,
        default_model: str,
        mesh_ep: tuple[str, int],
        ollama_ep: tuple[str, int],
        chat_enabled: bool,
        agents_file: str = "",
    ):
        self.configured_backend = configured_backend
        self.default_model = default_model
        self.mesh_ep = mesh_ep
        self.ollama_ep = ollama_ep
        self.chat_enabled = chat_enabled
        self.agents_file = agents_file
        self.hostname = socket.gethostname() or "localhost"
        self._lock = threading.Lock()
        self._cached_at = 0.0
        self._payload: dict | None = None

    def get(self, force: bool = False) -> dict:
        now = time.monotonic()
        with self._lock:
            if (
                not force
                and self._payload is not None
                and (now - self._cached_at) < STATUS_CACHE_TTL_SEC
            ):
                return self._payload
        payload = self._probe()
        with self._lock:
            self._payload = payload
            self._cached_at = time.monotonic()
        return payload

    def _probe(self) -> dict:
        nodes: list[dict] = []
        mesh_models: list[str] = []
        ollama_models: list[str] = []

        agents = load_configured_agents(self.agents_file)
        agent_backends = {agent["backend"] for agent in agents}
        probe_mesh = (
            self.configured_backend in ("auto", "mesh") or "mesh" in agent_backends
        )
        probe_ollama = (
            self.configured_backend in ("auto", "ollama") or "ollama" in agent_backends
        )
        prefer_ollama = self.configured_backend == "ollama"
        mesh_default = (
            self.default_model if self.configured_backend != "ollama" else ""
        )
        ollama_default = (
            self.default_model if self.configured_backend != "mesh" else ""
        )

        if probe_mesh:
            inv, latency_ms = http_get_json(self.mesh_ep, "/v1/models")
            if inv is not None:
                raw_models = inv.get("data")
                if isinstance(raw_models, list):
                    mesh_models = [
                        str(m["id"])
                        for m in raw_models
                        if isinstance(m, dict) and m.get("id")
                    ]
                nodes.append(
                    {
                        "id": "local-mesh",
                        "host": self.hostname,
                        "nodeType": "gpu-box",
                        "backend": "mesh",
                        "activeModel": _pick_model(mesh_models, mesh_default, "idle"),
                        "models": mesh_models,
                        "vramUsedGb": 0.0,
                        "vramTotalGb": 0.0,
                        "tokensPerSec": 0.0,
                        "latencyMs": latency_ms,
                        "status": "healthy" if mesh_models else "degraded",
                    }
                )

        if probe_ollama:
            tags, latency_ms = http_get_json(self.ollama_ep, "/api/tags")
            if tags is not None:
                raw_tags = tags.get("models")
                if isinstance(raw_tags, list):
                    ollama_models = [
                        str(m["name"])
                        for m in raw_tags
                        if isinstance(m, dict) and m.get("name")
                    ]
                vram_used_gb = 0.0
                active_ollama = _pick_model(ollama_models, ollama_default, "idle")
                ps_data, _ = http_get_json(self.ollama_ep, "/api/ps", timeout=1.0)
                if (
                    ps_data
                    and isinstance(ps_data.get("models"), list)
                    and ps_data["models"]
                ):
                    first_loaded = ps_data["models"][0]
                    if isinstance(first_loaded, dict):
                        active_ollama = str(first_loaded.get("name") or active_ollama)
                        vram_bytes = 0
                        for m in ps_data["models"]:
                            if not isinstance(m, dict):
                                continue
                            v = m.get("size_vram")
                            if v is None or isinstance(v, bool):
                                continue
                            try:
                                vram_bytes += int(v)
                            except (TypeError, ValueError, OverflowError):
                                continue
                        vram_used_gb = round(vram_bytes / (1024**3), 1)
                nodes.append(
                    {
                        "id": "local-ollama",
                        "host": self.hostname,
                        "nodeType": "laptop",
                        "backend": "ollama",
                        "activeModel": active_ollama,
                        "models": ollama_models,
                        "vramUsedGb": vram_used_gb,
                        "vramTotalGb": 0.0,
                        "tokensPerSec": 0.0,
                        "latencyMs": latency_ms,
                        "status": "healthy" if ollama_models else "degraded",
                    }
                )

        if prefer_ollama and ollama_models:
            active_backend = "ollama"
            resolved_model = _pick_model(ollama_models, ollama_default, "qwen2.5-coder")
        elif mesh_models:
            active_backend = "mesh"
            resolved_model = _pick_model(mesh_models, mesh_default, "Qwen3-8B-Q4_K_M")
        elif ollama_models:
            active_backend = "ollama"
            resolved_model = _pick_model(ollama_models, ollama_default, "qwen2.5-coder")
        elif prefer_ollama and any(n["backend"] == "ollama" for n in nodes):
            active_backend = "ollama"
            resolved_model = ollama_default or "qwen2.5-coder"
        elif any(n["backend"] == "mesh" for n in nodes):
            active_backend = "mesh"
            resolved_model = mesh_default or "Qwen3-8B-Q4_K_M"
        elif any(n["backend"] == "ollama" for n in nodes):
            active_backend = "ollama"
            resolved_model = ollama_default or "qwen2.5-coder"
        else:
            active_backend = "standby"
            resolved_model = self.default_model or (
                "qwen2.5-coder" if prefer_ollama else "Qwen3-8B-Q4_K_M"
            )

        def _model_for_backend(backend: str) -> str:
            if backend == active_backend:
                return resolved_model
            for node in nodes:
                active = node.get("activeModel")
                if node.get("backend") == backend and active and active != "idle":
                    return str(active)
            for node in nodes:
                served = node.get("models") or []
                if node.get("backend") == backend and served:
                    return str(served[0])
            if self.default_model and self.configured_backend == backend:
                return self.default_model
            return "qwen2.5-coder" if backend == "ollama" else "Qwen3-8B-Q4_K_M"

        for agent in agents:
            if not agent["model"]:
                agent["model"] = _model_for_backend(agent["backend"])

        return {
            "activeBackend": active_backend,
            "configuredBackend": self.configured_backend,
            "configuredModel": self.default_model,
            "defaultModel": resolved_model,
            "chatEnabled": self.chat_enabled,
            "host": self.hostname,
            "nodes": nodes,
            "agents": agents,
            "harnesses": probe_harnesses(),
            "extensions": scan_goose_extensions(),
        }


