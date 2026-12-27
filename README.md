<p align="center">
  <img src="assets/logo.svg" alt="cadre banner" width="680" />
</p>

<p align="center">
  <a href="https://github.com/kleinbem-dev/cadre/actions/workflows/check.yaml"><img src="https://github.com/kleinbem-dev/cadre/actions/workflows/check.yaml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="License: MIT"></a>
  <a href="BRANDING.md"><img src="https://img.shields.io/badge/Identity-Cadre%20%E2%97%88-f59e0b?style=flat-square" alt="Branding"></a>
</p>

---

**`cadre`** brings private, autonomous AI teammates directly onto your machines and into your team channels.
Powered by [Goose](https://github.com/aaif-goose/goose) and Agent Client Protocol (ACP) adapters (`goose`, `buzz-agent`, `pi-acp`, `codex-acp`, plus the cloud-backed `amp-acp` and `claude-agent-acp`), and backed by your choice of local compute—whether a single [Ollama](https://ollama.ai) instance on your laptop or a distributed [MeshLLM](https://github.com/Mesh-LLM/mesh-llm) cluster split across your GPU boxes.

No cloud API keys required (only `amp-acp` and `claude-agent-acp` use one, for their vendor's models). No telemetry. With the local harnesses, inference runs entirely on your hardware (Buzz agents talk only to your configured relays and whatever network resources their tools access).

```bash
nix run github:kleinbem-dev/cadre
```

---

## What It Does

1. **In Team Chat:** Autonomous members of your [Buzz](https://github.com/block/buzz) relays via `buzz-acp`. Team members `@mention` agents in channels or threads to debug code, audit diffs, or run commands (defaults to owner-only authorization; configure `respondTo` for team allowlists or open channels).
2. **In Your Terminal & Editor:** Interactive pairing sessions (`cadre`, `cadre --agent @reviewer`), local multi-pass LLM code review (`cadre review`), cross-agent instruction sync (`cadre rules`), and readiness diagnostics (`cadre doctor`).
3. **Flexible Compute:** Switch between **Ollama** or **MeshLLM** with a single flag. If you have multiple devices, MeshLLM splits models too large for one machine across your fleet.

---

## Architecture & Compute Backends

```text
               ┌────────────────────────────────────────────────────────────────────────────────────────┐
               │                                        SURFACES                                        │
               │  Terminal (cadre)  │  Web Dashboard (cadre web)  │  Desktop (cadre gui)  │  Chat (buzz) │
               └───────────────────────────────────────────┬────────────────────────────────────────────┘
                                   │  ACP (goose · buzz-agent · pi-acp · codex-acp · amp-acp · claude-agent-acp)
                                   ▼
               ┌────────────────────────────────────────────────────────┐
               │                        CADRE                           │
               │     Declarative Teammates, Builder Toolkit & MCP       │
               └───────────────────┬────────────────────────────────────┘
                                   │  OpenAI-Compatible Local API
                                   ▼
        ┌──────────────────────────────────────────────────────────────────────┐
        │                        LOCAL COMPUTE LAYER                           │
        │                                                                      │
        │  [Backend: Ollama]                [Backend: MeshLLM]                 │
        │  Single-node, instant setup       Distributed across fleet           │
        │  localhost:11434                  localhost:9337                     │
        │                                   ┌────────────┐     ┌────────────┐  │
        │                                   │ Laptop (8B)├─────┤ GPU (32B)  │  │
        └───────────────────────────────────┴────────────┴─────┴────────────┴──┘
```

---

## Quickstart

### 1. Run Directly with Nix

The `gui`, `chat`, `review`, and `rules` commands dispatch to `berd`, `buzz-app` (or `buzz`), `block-review` (`review`), and `ai-rules` on `PATH`. Enable `services.cadre.desktop.enable` and `services.cadre.tools.enable` to install them declaratively.

```bash
# Terminal pairing assistant (Goose in CLI):
nix run github:kleinbem-dev/cadre

# Check local inference, ACP harnesses, toolkit, and MCP extension readiness:
nix run github:kleinbem-dev/cadre -- doctor

# Pair with a specific declarative teammate:
nix run github:kleinbem-dev/cadre -- --agent @reviewer

# Run local LLM code review over git changes (via block/review):
nix run github:kleinbem-dev/cadre -- review -- -base main

# Web Dashboard (SvelteKit + local inference telemetry, MCP readiness & chat):
nix run github:kleinbem-dev/cadre -- web

# Desktop GUI (Berd window on your local backend):
nix run github:kleinbem-dev/cadre -- gui

# Team Chat (Buzz client):
nix run github:kleinbem-dev/cadre -- chat
```

---

## Add It to Your Flake

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    cadre.url = "github:kleinbem-dev/cadre";
  };
}
```

Then import one module, or both:

- **`cadre.nixosModules.default`:** the node as a system service, plus packages for every user. It applies `cadre.overlays.default` itself.
- **`cadre.homeManagerModules.default`:** goose, the tools and desktop apps for one user, on NixOS, any Linux or macOS. On NixOS, users opt in one by one.

With both on one NixOS machine, the home-manager module picks up the system node: it doesn't start a second one, uses its backend, package and models, and doesn't install again what `services.cadre` already installs system-wide.

---

## Fleet Setup (NixOS)

Run `cadre` as a system service on your machines (and optionally self-host a Buzz relay via `cadre.nixosModules.buzz-relay`):

```nix
{
  inputs.cadre.url = "github:kleinbem-dev/cadre";

  outputs = { nixpkgs, cadre, ... }: {
    nixosConfigurations.desktop = nixpkgs.lib.nixosSystem {
      modules = [
        cadre.nixosModules.default
        {
          services.cadre = {
            enable = true;
            autoStart = true; # or false on workstations so idle memory doesn't starve builds
            tools.enable = true; # Block toolkit: review, ai-rules, braindump, codecrucible, buzz-cli, Nostr git helpers, nono sandbox, …
            desktop.enable = true; # installs Berd GUI and Buzz chat alongside CLI
            backend = "mesh"; # or "ollama"
            models = [ "Qwen3-14B-Q4_K_M" ];
            # package = pkgs.mesh-llm-cuda;  # NVIDIA; mesh-llm-rocm for AMD, mesh-llm-vulkan for any Vulkan GPU

            # Define reusable AI teammates for CLI (`cadre --agent @reviewer`, always Goose CLI) and Web:
            agents.reviewer = {
              name = "Cadre Reviewer";
              role = "Code Reviewer & Security Auditor";
              harness = "goose"; # installs the ACP adapter package (goose | buzz-agent | pi-acp | codex-acp | amp-acp | claude-agent-acp); CLI sessions always run Goose
              systemPrompt = "Audit diffs for correctness, security invariants, and simplicity.";
              tools = [ "git" "review" ];
            };

            # Host the Cadre web dashboard daemon:
            web = {
              enable = true;
              port = 8384;
              # enableChatProxy = true; # opt-in /api/chat on non-loopback listeners behind auth
            };

            # Deploy autonomous teammates into your Buzz team chat:
            buzz.agents.dev = {
              relayUrl = "wss://buzz.example.com";
              privateKeyFile = "/run/secrets/buzz-cadre-key";
              harness = "goose"; # goose | buzz-agent | pi-acp | codex-acp | amp-acp | claude-agent-acp
              # environmentFile = "/run/secrets/buzz-amp.env"; # AMP_API_KEY for amp-acp, ANTHROPIC_API_KEY for claude-agent-acp
              sessionPolicy = "thread"; # channel | thread
              respondTo = "owner-only"; # or "allowlist", "anyone"
              owner = "hex-pubkey-here";
              # parallel = 3; # answer several channels or threads at once
              # heartbeat = { interval = 3600; prompt = "Check the open reviews."; };
              # teamInstructions = "Keep replies short.";
              # git = { name = "Cadre Dev"; email = "dev@bots.example.com"; signingKeyFile = "/run/secrets/dev-ssh-key"; };
            };
          };
        }
      ];
    };
  };
}
```

The first machine creates the mesh and prints an invite token at its first start (`journalctl -u mesh-llm`). Other machines join by providing the token in `services.cadre.joinFile`.

On a system with an ephemeral root, keep `config.services.cadre.stateDirectories` (node identity, model cache, agent homes) across reboots.

---

## Any Linux or macOS (Home Manager)

Run `cadre` as a user service without needing NixOS. On NixOS with `services.cadre` enabled, the same module follows the system node instead of running its own:

```nix
{ lib, pkgs, cadre, ... }:
{
  imports = [ cadre.homeManagerModules.default ];

  services.cadre = {
    enable = true;
    tools.enable = true;
    desktop.enable = true; # adds Cadre (Berd) and Cadre (Buzz) menu entries on Linux
    backend = "mesh";
    models = [ "Qwen3-8B-Q4_K_M" ];
    # A goose teammate is also a goose subagent (~/.config/goose/agents/reviewer.md),
    # so a goose session can hand work to it:
    agents.reviewer = {
      name = "Cadre Reviewer";
      role = "Code Reviewer";
      tools = [ "git" "review" ];
    };

    # MCP servers as Goose extensions, merged into ~/.config/goose/config.yaml
    # (Goose keeps writing that file; only the declared keys are enforced, except
    # an existing `enabled` value is preserved rather than overwritten. Ensure
    # `pkgs` provides `buzz-dev-mcp`, e.g. via Cadre's `overlay.nix`):
    goose.extensions.buzz.cmd = lib.getExe pkgs.buzz-dev-mcp;
    # goose.settings.GOOSE_MODE = "smart_approve"; # any other config.yaml key
    # goose.enableMcpIntegration = true; # also home-manager's programs.mcp.servers (shared with claude-code, codex, …)
    # goose.permissions.developer__shell = "ask_before"; # merged into permission.yaml
    # goose.hints = "Prefer small commits."; # ~/.config/goose/.goosehints, for every session

    # goose.model = "Qwen3-8B-Q4_K_M"; # defaults to the first of models; null leaves it to `goose configure`

    # Goose as an ACP server (HTTP/WebSocket) and recipes on timers, as systemd user units:
    # goose.serve = { enable = true; secretKeyFile = "/run/user/1000/secrets/goose-key"; };
    # goose.jobs.standup = { recipe = ./recipes/standup.yaml; schedule = "Mon..Fri 08:30"; };
    # goose.contextLimit = 65536; # for plain `goose`; `cadre session` and `cadre gui` use the limit MeshLLM reports
  };
}
```

---

## Ecosystem Packages

`cadre` packages and dogfoods the self-hosted AI agent stack for Nix:

| Package | Purpose |
| :--- | :--- |
| **`cadre`** / **`cadre-ai`** | Unified launcher, readiness doctor, and local telemetry server |
| **`cadre-web`** | Static Svelte 5 web cockpit and local telemetry UI |
| **`goose-cli`**, **`buzz-agent`**, **`pi-acp`**, **`codex-acp`**, **`amp-acp`**, **`claude-agent-acp`** | Supported Agent Client Protocol (ACP) harnesses (`amp-acp` and `claude-agent-acp` unfree, in `legacyPackages`) |
| **`mesh-llm`** (`mesh-llm-cuda`, `mesh-llm-rocm`, `mesh-llm-vulkan` for GPUs) | Distributed LLM inference over peer-to-peer mesh |
| **`buzz-app`**, **`buzz-cli`**, **`buzz-relay`**, **`buzz-acp`**, **`buzz-dev-mcp`** | Self-hosted Nostr team chat, relay (`nixosModules.buzz-relay`), ACP bridge, and MCP server |
| **`berd`** | Native desktop workspace for local Goose agents |
| **`goose-desktop`** (nixpkgs, x86_64-linux) | Goose's own desktop app, installed with `desktop.enable`; reads the same `config.yaml` |
| **`block-review`**, **`ai-rules`**, **`braindump`** | Local git diff reviewer (`review`), cross-agent rule manager, and session exporter |
| **`codecrucible`**, **`agent-task-queue`**, **`aittributor`** | LLM security audit with SARIF output, MCP queue for agents' expensive commands, and AI-attribution commit hook |
| **`git-credential-nostr`**, **`git-sign-nostr`** | Git login and commit signing for Buzz's Nostr-hosted repositories |

---

## License

MIT © [kleinbem](https://github.com/kleinbem)
