"""Agent catalog loader, Goose extension scanner, and ACP harness probes."""

import json
import os
import shutil

from .http_client import ACP_HARNESSES


def _resolve_agents_path(explicit: str) -> str:
    candidates = [explicit, os.environ.get("CADRE_AGENTS_FILE", "")]
    xdg_cfg = os.environ.get("XDG_CONFIG_HOME") or os.path.join(
        os.path.expanduser("~"), ".config"
    )
    candidates.append(os.path.join(xdg_cfg, "cadre", "agents.json"))
    candidates.append("/etc/cadre/agents.json")
    for path in candidates:
        if path and os.path.isfile(path):
            return path
    return ""


def load_configured_agents(explicit_path: str) -> list[dict]:
    path = _resolve_agents_path(explicit_path)
    if not path:
        return []
    try:
        with open(path, "rb") as f:
            raw = json.loads(f.read(262_144).decode("utf-8"))
    except (OSError, UnicodeDecodeError, ValueError):
        return []
    if not isinstance(raw, list):
        return []

    agents: list[dict] = []
    for item in raw[:32]:
        if not isinstance(item, dict):
            continue
        agent_id = str(item.get("id") or "").strip()
        if not agent_id:
            continue
        harness = str(item.get("harness") or "goose").strip()
        if harness not in ACP_HARNESSES:
            harness = "goose"
        backend = str(item.get("backend") or "mesh").strip()
        if backend not in ("mesh", "ollama"):
            backend = "mesh"
        raw_tools = item.get("tools")
        tools = (
            [str(t).strip() for t in raw_tools if str(t).strip()][:16]
            if isinstance(raw_tools, list)
            else []
        )
        entry: dict = {
            "id": agent_id,
            "handle": str(item.get("handle") or f"@{agent_id}").strip(),
            "name": str(item.get("name") or agent_id).strip(),
            "role": str(item.get("role") or "Autonomous AI Teammate").strip(),
            "description": str(
                item.get("description") or "Private AI teammate on local compute."
            ).strip(),
            "avatar": str(item.get("avatar") or "◈").strip() or "◈",
            "harness": harness,
            "backend": backend,
            "model": str(item.get("model") or "").strip(),
            "tools": tools,
            "status": "idle",
        }
        sys_prompt = item.get("systemPrompt")
        if isinstance(sys_prompt, str) and sys_prompt.strip():
            entry["systemPrompt"] = sys_prompt.strip()[:16_384]
        agents.append(entry)
    return agents


def scan_goose_extensions(config_path: str | None = None) -> list[dict]:
    """Extract only safe metadata (id, name, type, enabled) from Goose config.yaml."""
    if not config_path:
        xdg_cfg = os.environ.get("XDG_CONFIG_HOME") or os.path.join(
            os.path.expanduser("~"), ".config"
        )
        config_path = os.path.join(xdg_cfg, "goose", "config.yaml")
    if not os.path.isfile(config_path):
        return []
    try:
        with open(config_path, "rb") as f:
            lines = f.read(262_144).decode("utf-8", errors="replace").splitlines()
    except OSError:
        return []

    in_extensions = False
    current: dict | None = None
    results: list[dict] = []

    def _strip_scalar(val: str) -> str:
        v = val.strip()
        if not v or v.startswith("#"):
            return ""
        if v[0] in ("'", '"'):
            quote = v[0]
            out: list[str] = []
            escaped = False
            for ch in v[1:]:
                if escaped:
                    out.append(ch)
                    escaped = False
                elif quote == '"' and ch == "\\":
                    escaped = True
                elif ch == quote:
                    return "".join(out)
                else:
                    out.append(ch)
            return "".join(out)
        for idx, ch in enumerate(v):
            if ch == "#" and idx > 0 and v[idx - 1].isspace():
                return v[:idx].rstrip()
        return v

    def _strip_comment(line: str) -> str:
        in_quote = ""
        escaped = False
        for idx, ch in enumerate(line):
            if in_quote:
                if escaped:
                    escaped = False
                elif in_quote == '"' and ch == "\\":
                    escaped = True
                elif ch == in_quote:
                    in_quote = ""
            elif ch in ('"', "'"):
                in_quote = ch
            elif ch == "#" and idx > 0 and line[idx - 1].isspace():
                return line[:idx].rstrip()
        return line

    for raw_line in lines:
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent == 0:
            if current is not None:
                results.append(current)
                current = None
            in_extensions = _strip_comment(stripped) == "extensions:"
            continue
        if not in_extensions:
            continue
        uncommented = _strip_comment(stripped)
        if indent == 2 and uncommented.endswith(":") and ":" not in uncommented[:-1]:
            if current is not None:
                results.append(current)
            ext_id = _strip_scalar(uncommented[:-1])
            if ext_id:
                current = {
                    "id": ext_id,
                    "name": ext_id,
                    "type": "stdio",
                    "enabled": True,
                }
            else:
                current = None
        elif indent == 4 and current is not None and ":" in stripped:
            key, raw_val = stripped.split(":", 1)
            key = key.strip()
            val = _strip_scalar(raw_val)
            if key == "name" and val:
                current["name"] = val[:64]
            elif key == "type" and val:
                current["type"] = val[:32]
            elif key == "enabled":
                current["enabled"] = val.lower() not in ("false", "0", "no", "off")

    if current is not None:
        results.append(current)
    return results[:32]


def probe_harnesses() -> list[dict]:
    return [
        {"id": name, "available": shutil.which(name) is not None}
        for name in ACP_HARNESSES
    ]


