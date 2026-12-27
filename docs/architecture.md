# Architecture

High-level module map, runtime boundaries, and invariants for `cadre`.

## System Overview

```mermaid
flowchart LR
  CLI["cadre CLI (pkgs/cadre/cadre.sh)"] --> Inference["Local Inference (mesh-llm / Ollama / llama.cpp)"]
  CLI --> Goose["Goose Teammates (goose-cli)"]
  CLI --> Server["HTTP Cockpit Server (pkgs/cadre/server.py)"]
  UI["Svelte 5 Web Cockpit (web/src/)"] --> Server
  Server --> Inference
  NixOS["NixOS Module (modules/nixos/)"] --> CLI
  HM["Home Manager Module (modules/home-manager/)"] --> CLI
```

## Layout & Key Entry Points

| Path | Role | Key Entry Points |
|---|---|---|
| `flake.nix`, `overlay.nix` | Exports `cadre-ai` + inference stack packages, NixOS and Home Manager modules, checks, and treefmt. | `flake.nix`, `overlay.nix` |
| `package.nix` | `nixpkgs`-ready derivation building `cadre-ai-web` (`importNpmLock`) and wrapping `pkgs/cadre/cadre.sh` + `pkgs/cadre/server.py`. | `package.nix` |
| `pkgs/cadre/` | Bash launcher (`cadre.sh`), thin HTTP entrypoint (`server.py`), and modular server package (`server_lib/`: `http_client.py`, `agents.py`, `cache.py`, `handler.py`). | `pkgs/cadre/cadre.sh`, `pkgs/cadre/server.py`, `pkgs/cadre/server_lib/` |
| `web/` | Static SvelteKit 3 + Svelte 5 + `@kleinbem/web-config` cockpit with `node --test` and `svelte-check` verification. | `web/src/routes/+page.svelte`, `web/src/lib/` |
| `modules/nixos/` | System-level `services.cadre` and Buzz ACP agent service definitions. | `modules/nixos/cadre.nix`, `modules/nixos/buzz-agents.nix` |
| `modules/home-manager/` | User-level `services.cadre` (systemd on Linux, launchd on macOS) plus Goose config/permission merge helpers. | `modules/home-manager/cadre.nix`, `modules/home-manager/goose-merge.sh` |
| `modules/shared/` | Shared agent metadata definitions consumed by both NixOS and Home Manager modules. | `modules/shared/agents.nix` |
| `tests/` | CLI/HTTP integration suite (`tests/cli.sh`), Python server unit tests (`tests/test_server.py`), NixOS/HM module checks (`tests/module.nix`, `tests/home-manager.nix`), and S3 cache push test (`tests/push-cache.sh`). | `tests/cli.sh`, `tests/test_server.py`, `tests/module.nix`, `tests/home-manager.nix` |

## Runtime Boundaries & Invariants

1. **Private by default:** `pkgs/cadre/cadre.sh` never defaults to `--auto` or `--publish`; nodes remain private unless joined with an explicit invite token.
2. **Loopback-restricted cockpit:** `pkgs/cadre/server.py` validates loopback endpoints and serves static web assets exclusively from the Nix-built `@webDir@`.
3. **Store-leak check:** `package.nix` fails the `cadre-ai-web` build if any `/nix/store/` path leaks into the static bundle.
4. **Pure frontend verification:** `web/` runs `npm test` and `npm run check` (`web-config check` + `svelte-check --fail-on-warnings`) inside the Nix derivation `checkPhase`.
