# services.cadre for home-manager: private AI teammates on your own compute.
# User service on any Linux (systemd) or macOS (launchd), NixOS or not.
{
  packages,
  legacyPackages ? { },
}:
{
  config,
  lib,
  pkgs,
  osConfig ? null,
  ...
}:

let
  cfg = config.services.cadre;
  # NixOS services.cadre on the same machine: its node serves this user too, and the
  # packages it installs system-wide aren't installed a second time.
  host = if osConfig == null then { } else osConfig.services.cadre or { };
  hostNode = host.enable or false;
  hostInstalls = part: hostNode && (host.${part}.enable or false);
  agentsLib = import ../shared/agents.nix { inherit lib; };
  hostSystem = pkgs.stdenv.hostPlatform.system;
  flakePkgs = packages.${hostSystem} // (legacyPackages.${hostSystem} or { });
  # nixpkgs ships an unrelated Ruby gem at `pkgs.cadre`, so only prefer `pkgs.cadre`
  # when the user applied this flake's overlay (`cadre-ai` is unambiguous).
  isOurCadre = pkg: (pkg.meta.homepage or "") == "https://github.com/kleinbem-dev/cadre";
  stack = lib.mapAttrs (
    name: package:
    if name == "cadre" then
      if pkgs ? cadre && isOurCadre pkgs.cadre then pkgs.cadre else pkgs.cadre-ai or package
    else
      pkgs.${name} or package
  ) flakePkgs;

  cadrePkg = stack.cadre.override {
    mesh-llm = if cfg.backend == "mesh" then cfg.package else null;
  };

  configFile = (pkgs.formats.toml { }).generate "mesh-llm-config.toml" (
    {
      version = 1;
      # Exit when a startup model fails to load, so the service manager retries it. The
      # default (best_effort) keeps the node up in standby with no model.
      runtime.startup_failure_policy = "fail_fast";
    }
    // lib.optionalAttrs (cfg.models != [ ]) {
      models = map (model: { inherit model; }) cfg.models;
    }
  );

  baseUrl =
    if cfg.backend == "ollama" then "http://127.0.0.1:11434/v1" else "http://127.0.0.1:9337/v1";

  defaultModel =
    if cfg.models != [ ] then
      builtins.head cfg.models
    else if cfg.backend == "ollama" then
      "qwen2.5-coder"
    else
      "Qwen3-8B-Q4_K_M";

  agentsJson = (pkgs.formats.json { }).generate "cadre-agents.json" (
    agentsLib.serializeAgents {
      inherit (cfg) agents;
      defaultBackend = cfg.backend;
    }
  );

  harnessPkgFor =
    h:
    {
      goose = stack.goose-cli;
      buzz-agent = stack.buzz-agent or null;
      pi-acp = stack.pi-acp or null;
      amp-acp = stack.amp-acp or null;
      codex-acp = stack.codex-acp or null;
      claude-agent-acp = stack.claude-agent-acp or null;
    }
    .${h};

  agentHarnessPkgs = lib.unique (
    lib.filter (p: p != null && !(hostInstalls "goose" && p == stack.goose-cli)) (
      map (a: harnessPkgFor a.harness) (lib.attrValues cfg.agents)
    )
  );

  providerConfig = {
    name = "cadre";
    engine = "openai";
    display_name = "cadre local inference";
    description = "Local inference via ${cfg.backend}";
    api_key_env = "";
    base_url = baseUrl;
    models = [
      {
        name = defaultModel;
        context_limit = cfg.goose.contextLimit;
      }
    ]
    ++ lib.optional (cfg.backend != "ollama" && defaultModel != "cadre") {
      name = "cadre";
      context_limit = cfg.goose.contextLimit;
    };
    timeout_seconds = 600;
    supports_streaming = true;
    requires_auth = false;
  };

  # Extensions as Goose stores them; `goose.settings` wins on conflicts. No
  # `env_keys`: the merge replaces lists, and Goose keeps its keyring names there.
  gooseExtensions = lib.mapAttrs (name: ext: {
    type = "stdio";
    inherit name;
    inherit (ext)
      enabled
      cmd
      args
      envs
      timeout
      ;
  }) cfg.goose.extensions;

  # home-manager's shared programs.mcp.servers, which claude-code, codex, opencode and
  # others read too. Older home-manager has neither the option nor lib.hm.mcp.
  mcpLib = lib.hm.mcp or { };
  mcpServers = lib.optionalAttrs (
    cfg.goose.enableMcpIntegration && (config.programs.mcp.enable or false)
  ) config.programs.mcp.servers;
  # home-manager writes `{env:NAME}`; goose expands `${NAME}`, for names in env_keys.
  envRefs =
    v: lib.concatLists (lib.filter lib.isList (builtins.split "\\{env:([A-Za-z_][A-Za-z0-9_]*)}" v));
  toGooseRefs =
    v:
    let
      refs = envRefs v;
    in
    builtins.replaceStrings (map (n: "{env:${n}}") refs) (map (n: "\${${n}}") refs) v;
  hasFileRefs = server: lib.any (v: lib.isAttrs v && v ? file) (lib.attrValues (server.env or { }));
  # File-backed env values: a wrapper reads them when goose starts the server.
  mcpExtension =
    name: server:
    let
      local =
        if mcpLib ? wrapEnvFilesCommand then
          mcpLib.wrapEnvFilesCommand { inherit pkgs name; } server
        else
          server;
      enabled = if mcpLib ? resolveEnabled then mcpLib.resolveEnabled server else server.enabled or null;
    in
    {
      inherit name;
      enabled = if enabled == null then true else enabled;
      timeout = 300;
    }
    // (
      if server.url or null != null then
        {
          type = "streamable_http";
          uri = toGooseRefs server.url;
          headers = lib.mapAttrs (_: toGooseRefs) (server.headers or { });
        }
        // (
          let
            keys = lib.unique (
              lib.concatMap envRefs ([ server.url ] ++ lib.attrValues (server.headers or { }))
            );
          in
          lib.optionalAttrs (keys != [ ]) { env_keys = keys; }
        )
      else
        {
          type = "stdio";
          cmd = toString local.command;
          args = local.args or [ ];
          envs = lib.filterAttrs (_: v: !lib.isAttrs v) (local.env or { });
        }
    );
  allGooseExtensions = lib.mapAttrs mcpExtension mcpServers // gooseExtensions;

  gooseSettings = lib.foldl' lib.recursiveUpdate { } [
    (lib.optionalAttrs (allGooseExtensions != { }) { extensions = allGooseExtensions; })
    (lib.optionalAttrs (cfg.goose.model != null) {
      providers.cadre = {
        enabled = true;
        configured = true;
        inherit (cfg.goose) model;
      };
    })
    cfg.goose.settings
  ];
  # Goose teammates as goose subagents, which a session can delegate to (goose's summon).
  gooseAgentFile =
    id: agent:
    let
      frontmatter = [
        "name: ${builtins.toJSON id}"
        "description: ${builtins.toJSON "${agent.role}: ${agent.description}"}"
      ]
      ++ lib.optional (agent.model != null) "model: ${builtins.toJSON agent.model}";
    in
    pkgs.writeText "${id}.md" ''
      ---
      ${lib.concatLines frontmatter}---

      ${
        if agent.systemPrompt != null then
          agent.systemPrompt
        else
          "You are ${agent.name}, ${agent.role}. ${agent.description}"
      }
    '';
  gooseAgentsDir = pkgs.linkFarm "cadre-goose-agents" (
    lib.mapAttrsToList (id: agent: {
      name = "${id}.md";
      path = gooseAgentFile id agent;
    }) (lib.filterAttrs (_: agent: agent.harness == "goose") cfg.agents)
  );
  gooseAgents = pkgs.writeShellApplication {
    name = "cadre-goose-agents";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
    ];
    text = builtins.readFile ./goose-agents.sh;
  };

  goosePermissions = pkgs.writeShellApplication {
    name = "cadre-goose-permissions";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.flock
      pkgs.jq
      pkgs.yq-go
    ];
    text = builtins.readFile ./goose-permissions.sh;
  };

  gooseMerge = pkgs.writeShellApplication {
    name = "cadre-goose-merge";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.yq-go
    ];
    text = builtins.readFile ./goose-merge.sh;
  };

  # systemd expands % specifiers in unit values, quoted or not.
  systemdEscape = builtins.replaceStrings [ "%" ] [ "%%" ];
  # User units don't get the login shell's PATH, which extensions' `cmd`s rely on.
  gooseUnitEnv = [
    "GOOSE_TELEMETRY_OFF=1"
    "PATH=${config.home.profileDirectory}/bin:/run/wrappers/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin"
  ];
  gooseServe = pkgs.writeShellScript "cadre-goose-serve" ''
    set -euo pipefail
    GOOSE_SERVER__SECRET_KEY=$(${lib.getExe' pkgs.coreutils "cat"} ${lib.escapeShellArg (toString cfg.goose.serve.secretKeyFile)})
    export GOOSE_SERVER__SECRET_KEY
    exec ${
      lib.escapeShellArgs (
        [
          (lib.getExe stack.goose-cli)
          "serve"
          "--host"
          cfg.goose.serve.host
          "--port"
          (toString cfg.goose.serve.port)
        ]
        ++ lib.optional cfg.goose.serve.enableScheduler "--enable-scheduler"
        ++ cfg.goose.serve.extraArgs
      )
    }
  '';

  node = pkgs.writeShellScript "cadre-mesh-node" ''
    set -euo pipefail
    ${lib.getExe' pkgs.coreutils "install"} -D -m 0600 ${configFile} "$HOME/.mesh-llm/config.toml"
    exec ${
      lib.escapeShellArgs (
        [
          (lib.getExe cfg.package)
          "serve"
          "--log-format"
          "json"
          "--bind-port"
          (toString cfg.meshPort)
        ]
        ++ lib.optionals (cfg.joinFile != null) [
          "--join-file"
          cfg.joinFile
        ]
        ++ cfg.extraArgs
      )
    }
  '';
in
{
  options.services.cadre = {
    enable = lib.mkEnableOption "cadre: private AI teammates on your own compute";

    backend = lib.mkOption {
      type = lib.types.enum [
        "mesh"
        "ollama"
      ];
      default = if hostNode then host.backend or "mesh" else "mesh";
      defaultText = lib.literalMD "`osConfig.services.cadre.backend` where that is enabled, else `\"mesh\"`";
      description = ''
        The local inference backend: mesh (MeshLLM) or ollama.
        With Ollama, ensure your selected model is pulled before first launch
        (e.g. `ollama pull qwen2.5-coder`).
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default =
        if hostNode && (host.backend or "mesh") == cfg.backend && host ? package then
          host.package
        else if cfg.backend == "ollama" then
          pkgs.ollama
        else
          stack.mesh-llm;
      defaultText = lib.literalMD "`osConfig.services.cadre.package` where that is enabled with the same backend, else `pkgs.ollama` or `cadre.packages.\${system}.mesh-llm`";
      description = ''
        The backend's package. Pick the variant your GPU needs:
        `mesh-llm-cuda`, `-rocm` or `-vulkan`, or for Ollama `ollama-cuda`,
        `ollama-rocm` or `ollama-vulkan`. The plain packages run on the CPU.
      '';
    };

    models = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = if hostNode then host.models or [ ] else [ ];
      defaultText = lib.literalMD "`osConfig.services.cadre.models` where that is enabled, else `[ ]`";
      example = [ "Qwen3-8B-Q4_K_M" ];
      description = ''
        Models this node serves. For the mesh backend (`backend = "mesh"`),
        names from MeshLLM's catalog or paths to GGUF files. For Ollama
        (`backend = "ollama"`), model names pulled from Ollama (e.g. `[ "qwen2.5-coder" ]`).
      '';
    };

    joinFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/user/1000/secrets/cadre-join";
      description = ''
        File with the mesh's invite token. `null` creates a mesh of its own:
        the first node.
      '';
    };

    meshPort = lib.mkOption {
      type = lib.types.port;
      default = 7842;
      description = "UDP port for the mesh's traffic between nodes.";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra arguments for `mesh-llm serve` (when using mesh backend).";
    };

    node.enable = lib.mkOption {
      type = lib.types.bool;
      default = !hostNode;
      defaultText = lib.literalExpression "!osConfig.services.cadre.enable";
      description = ''
        Whether to run the inference backend as this user's service. Off where
        something else already serves the local API, such as NixOS
        `services.cadre` on the same machine (the default there): the CLI, the
        Goose provider, the teammates and the desktop entries then use that one.
      '';
    };

    autoStart = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Start the node at login. Off, start it by hand (for mesh: `systemctl --user
        start mesh-llm` or `launchctl start org.nix-community.home.mesh-llm`;
        for ollama: `systemctl --user start ollama` or `launchctl start org.nix-community.home.ollama`):
        a big model holds its memory as long as the node runs.
      '';
    };

    goose = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to install goose and cadre CLI, set up for the local node.";
      };

      model = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = lib.findFirst (_: true) null cfg.models;
        defaultText = lib.literalMD "the first of `services.cadre.models`, if any";
        example = "Qwen3-8B-Q4_K_M";
        description = ''
          Model Goose's `cadre` provider asks the local node for, enforced in
          `config.yaml` like `goose.settings`. `null` leaves it to `goose configure`.
        '';
      };

      contextLimit = lib.mkOption {
        type = lib.types.ints.positive;
        default = 32768;
        description = ''
          Context limit in tokens of the `cadre` provider, which goose plans
          compaction with. `cadre session` and `cadre gui` use the limit the
          MeshLLM node reports for the model instead.
        '';
      };

      settings = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
        example = lib.literalExpression ''
          {
            active_provider = "cadre";
            providers.cadre = {
              enabled = true;
              configured = true;
              model = "Qwen3-8B-Q4_K_M";
            };
          }
        '';
        description = ''
          Keys to enforce in `~/.config/goose/config.yaml`. Goose writes that file
          itself (`goose configure`, toggles in Berd), so it stays a real file: on
          every activation these keys are deep-merged over it (lists are replaced,
          not appended) and every key not declared here is left alone. A key dropped
          from here is removed again, unless it was changed in Goose since; a dropped
          extension is removed whole. No secrets: the values end up in the
          world-readable Nix store.
        '';
      };

      permissions = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.enum [
            "always_allow"
            "ask_before"
            "never_allow"
          ]
        );
        default = { };
        example = {
          developer__shell = "ask_before";
          github__delete_repository = "never_allow";
        };
        description = ''
          Tool permissions (`<extension>__<tool>`) to enforce in
          `~/.config/goose/permission.yaml`, which Goose also writes when you
          answer "always allow". A declared tool is moved to its level and every
          other entry is kept. A tool dropped from here is taken out of the level
          cadre put it in again, so Goose treats it as it would without cadre.
          Goose asks per tool only in its `approve` and `smart_approve` modes
          (`GOOSE_MODE`).
        '';
      };

      hints = lib.mkOption {
        type = lib.types.nullOr lib.types.lines;
        default = null;
        example = "Prefer small, reviewable commits.";
        description = ''
          Global hints for every Goose session, written to
          `~/.config/goose/.goosehints`. Goose adds a project's own
          `.goosehints` and `AGENTS.md` to them. `null` leaves the file alone.
        '';
      };

      enableMcpIntegration = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to add home-manager's {option}`programs.mcp.servers` to Goose as
          extensions: local ones as `stdio`, remote ones (`url`) as
          `streamable_http`. Env values from files (`env.<name>.file`) are read
          by a wrapper when Goose starts the server, so they stay out of the Nix
          store. `goose.extensions` wins on a name both declare.
        '';
      };

      extensions = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              cmd = lib.mkOption {
                type = lib.types.str;
                example = lib.literalExpression "lib.getExe pkgs.buzz-dev-mcp";
                description = "Command that starts the MCP server on stdio.";
              };
              args = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Arguments for `cmd`.";
              };
              envs = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
                description = "Environment variables for the server. No secrets: they end up in the Nix store.";
              };
              timeout = lib.mkOption {
                type = lib.types.ints.positive;
                default = 300;
                description = "Seconds Goose waits for a tool call of this server.";
              };
              enabled = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = ''
                  Whether the extension starts switched on. Only its first state:
                  once it is in `config.yaml`, Goose's own toggle is kept.
                '';
              };
            };
          }
        );
        default = { };
        example = lib.literalExpression ''
          {
            buzz.cmd = lib.getExe pkgs.buzz-dev-mcp;
          }
        '';
        description = ''
          MCP servers (stdio) to register as Goose extensions, merged into
          `config.yaml` like `goose.settings`. `cadre doctor` and the web
          dashboard list them.
        '';
      };

      serve = {
        enable = lib.mkEnableOption ''
          `goose serve`, Goose as an ACP server over HTTP and WebSocket, as a
          user service (Linux). Clients authenticate with the secret key'';

        host = lib.mkOption {
          type = lib.types.str;
          default = "127.0.0.1";
          description = "Address to listen on. Anything but loopback should also use `extraArgs` for TLS.";
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 3284;
          description = "Port to listen on.";
        };

        secretKeyFile = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "/run/user/1000/secrets/goose-server-key";
          description = ''
            File with the key clients must present (`GOOSE_SERVER__SECRET_KEY`),
            read when the service starts so it stays out of the Nix store.
          '';
        };

        enableScheduler = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether the server also runs Goose's own scheduled recipes (`goose schedule add`).";
        };

        extraArgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [
            "--tls"
            "--with-builtin"
            "developer"
          ];
          description = "Extra arguments for `goose serve`.";
        };
      };

      jobs = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              recipe = lib.mkOption {
                type = lib.types.either lib.types.path lib.types.str;
                example = lib.literalExpression "./recipes/daily-report.yaml";
                description = "Recipe file, or the name of one Goose finds (`~/.config/goose/recipes`, `GOOSE_RECIPE_PATH`).";
              };
              schedule = lib.mkOption {
                type = lib.types.str;
                example = "Mon..Fri 08:30";
                description = "When to run it, as a systemd `OnCalendar` expression.";
              };
              params = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
                description = "Recipe parameters (`--params KEY=VALUE`). No secrets: they end up in the Nix store.";
              };
              workingDirectory = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = "/home/alice/src/project";
                description = "Directory the recipe runs in; `null` is the home directory.";
              };
            };
          }
        );
        default = { };
        description = ''
          Goose recipes run on a schedule, each as a systemd user timer and
          service `cadre-goose-job-<name>` (Linux). Sessions are kept, so
          `goose session list` shows each run. Missed runs catch up at the
          next login.
        '';
      };
    };

    tools.enable = lib.mkEnableOption "Block builder toolkit (review, ai-rules, braindump, buzz-cli, buzz-dev-mcp, codecrucible, agent-task-queue, aittributor, Nostr git helpers) and the nono agent sandbox";

    desktop.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to install Cadre desktop surfaces (Berd GUI and Buzz team chat)
        with desktop application menu entries.
      '';
    };

    agents = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule agentsLib.agentSubmodule);
      default = { };
      example = lib.literalExpression ''
        {
          reviewer = {
            name = "Cadre Reviewer";
            role = "Code Reviewer & Security Auditor";
            harness = "goose";
            tools = [ "git" "review" ];
          };
        }
      '';
      description = ''
        Declarative AI teammates exposed to `cadre session --agent <id>`,
        `cadre agents`, and `cadre web`. Those with the goose harness are also
        goose subagents (`~/.config/goose/agents/<id>.md`), which a goose
        session can hand work to.
      '';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions =
          (lib.mapAttrsToList (name: _: {
            assertion = builtins.match "^[a-zA-Z0-9_-]+$" name != null;
            message = "services.cadre.agents name '${name}' must match ^[a-zA-Z0-9_-]+$";
          }) cfg.agents)
          ++ (lib.mapAttrsToList (name: server: {
            assertion = mcpLib ? wrapEnvFilesCommand || !hasFileRefs server;
            message = "programs.mcp.servers.${name}: env values from files need a newer home-manager (lib.hm.mcp.wrapEnvFilesCommand) for services.cadre.goose.enableMcpIntegration.";
          }) mcpServers)
          ++ (lib.mapAttrsToList (name: agent: {
            assertion = harnessPkgFor agent.harness != null;
            message = "services.cadre.agents.${name}: harness package '${agent.harness}' is unavailable on ${hostSystem}.";
          }) cfg.agents);
      }

      (lib.mkIf (cfg.agents != { }) {
        xdg.configFile."cadre/agents.json".source = agentsJson;
        home.packages = agentHarnessPkgs;
      })

      (lib.mkIf
        (
          (cfg.goose.enable || cfg.tools.enable || (cfg.desktop.enable && pkgs.stdenv.hostPlatform.isLinux))
          && !(hostInstalls "goose" || hostInstalls "tools" || hostInstalls "desktop")
        )
        {
          home.packages = [ cadrePkg ];
        }
      )

      (lib.mkIf cfg.goose.enable {
        home.packages = lib.mkIf (!hostInstalls "goose") [ stack.goose-cli ];
        # goose otherwise asks to share usage data, with yes preselected.
        home.sessionVariables = {
          GOOSE_TELEMETRY_OFF = lib.mkDefault "1";
          CADRE_BACKEND = lib.mkDefault cfg.backend;
        };
        xdg.configFile = {
          "goose/custom_providers/cadre.json".text = builtins.toJSON providerConfig;
          "goose/.goosehints" = lib.mkIf (cfg.goose.hints != null) { text = cfg.goose.hints; };
        };
      })

      # Also with nothing declared: keys declared before are removed from config.yaml.
      (lib.mkIf cfg.goose.enable {
        home.activation.cadreGooseSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${lib.getExe gooseMerge} ${lib.escapeShellArg "${config.xdg.configHome}/goose/config.yaml"} ${
            (pkgs.formats.json { }).generate "cadre-goose-settings.json" gooseSettings
          } ${lib.escapeShellArg "${config.xdg.stateHome}/cadre/goose-declared.json"}
          run ${lib.getExe goosePermissions} ${lib.escapeShellArg "${config.xdg.configHome}/goose/permission.yaml"} ${
            (pkgs.formats.json { }).generate "cadre-goose-permissions.json" cfg.goose.permissions
          } ${lib.escapeShellArg "${config.xdg.stateHome}/cadre/goose-permissions.json"}
          run ${lib.getExe gooseAgents} ${lib.escapeShellArg "${config.xdg.configHome}/goose/agents"} ${gooseAgentsDir} ${lib.escapeShellArg "${config.xdg.stateHome}/cadre/goose-agents"}
        '';
      })

      (lib.mkIf (cfg.goose.serve.enable || cfg.goose.jobs != { }) {
        assertions = [
          {
            assertion = pkgs.stdenv.hostPlatform.isLinux;
            message = "services.cadre.goose.serve and goose.jobs run as systemd user units, so Linux only.";
          }
          {
            assertion = !cfg.goose.serve.enable || cfg.goose.serve.secretKeyFile != null;
            message = "services.cadre.goose.serve needs secretKeyFile: goose serve refuses to start without a key.";
          }
          {
            # Without it, goose has no cadre provider and none of goose.settings.
            assertion = cfg.goose.enable;
            message = "services.cadre.goose.serve and goose.jobs need services.cadre.goose.enable.";
          }
        ]
        ++ lib.mapAttrsToList (name: _: {
          assertion = builtins.match "^[a-zA-Z0-9_-]+$" name != null;
          message = "services.cadre.goose.jobs name '${name}' must match ^[a-zA-Z0-9_-]+$";
        }) cfg.goose.jobs;
      })

      (lib.mkIf (cfg.goose.serve.enable && pkgs.stdenv.hostPlatform.isLinux) {
        systemd.user.services.cadre-goose-serve = {
          Unit = {
            Description = "Goose ACP server";
            After = lib.optional cfg.node.enable "mesh-llm.service";
          };
          Service = {
            ExecStart = "${gooseServe}";
            Environment = gooseUnitEnv;
            Restart = "on-failure";
            RestartSec = 5;
            NoNewPrivileges = true;
          };
          Install.WantedBy = [ "default.target" ];
        };
      })

      (lib.mkIf (cfg.goose.jobs != { } && pkgs.stdenv.hostPlatform.isLinux) {
        systemd.user.services = lib.mapAttrs' (
          name: job:
          lib.nameValuePair "cadre-goose-job-${name}" {
            Unit = {
              Description = "Goose recipe ${name}";
              # A run caught up at login waits for the node.
              After = lib.optional cfg.node.enable "mesh-llm.service";
            };
            Service = {
              Type = "oneshot";
              # A script, so systemd neither expands % nor splits lines in the values.
              ExecStart = "${pkgs.writeShellScript "cadre-goose-job-${name}" ''
                exec ${
                  lib.escapeShellArgs (
                    [
                      (lib.getExe stack.goose-cli)
                      "run"
                      "--recipe"
                      # A Nix path is copied to the store, so the job outlives the checkout.
                      (if lib.isPath job.recipe then "${job.recipe}" else job.recipe)
                    ]
                    ++ lib.concatMap (k: [
                      "--params"
                      "${k}=${job.params.${k}}"
                    ]) (lib.attrNames job.params)
                  )
                }
              ''}";
              Environment = gooseUnitEnv;
              WorkingDirectory =
                if job.workingDirectory != null then systemdEscape job.workingDirectory else "%h";
              NoNewPrivileges = true;
            };
          }
        ) cfg.goose.jobs;
        systemd.user.timers = lib.mapAttrs' (
          name: job:
          lib.nameValuePair "cadre-goose-job-${name}" {
            Unit.Description = "Run the Goose recipe ${name}";
            Timer = {
              OnCalendar = job.schedule;
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          }
        ) cfg.goose.jobs;
      })

      (lib.mkIf cfg.tools.enable {
        home.packages = lib.mkIf (!hostInstalls "tools") (
          lib.concatLists [
            (lib.optional (stack ? block-review) stack.block-review)
            (lib.optional (stack ? ai-rules) stack.ai-rules)
            (lib.optional (stack ? braindump) stack.braindump)
            (lib.optional (stack ? buzz-cli) stack.buzz-cli)
            (lib.optional (stack ? buzz-dev-mcp) stack.buzz-dev-mcp)
            (lib.optional (stack ? git-credential-nostr) stack.git-credential-nostr)
            (lib.optional (stack ? git-sign-nostr) stack.git-sign-nostr)
            (lib.optional (stack ? codecrucible) stack.codecrucible)
            (lib.optional (stack ? agent-task-queue) stack.agent-task-queue)
            (lib.optional (stack ? aittributor) stack.aittributor)
            (lib.optional (pkgs ? nono && lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.nono) pkgs.nono)
          ]
        );
        # tq defaults to one /tmp/agent-task-queue, which a second user can't write.
        home.sessionVariables = lib.mkIf (stack ? agent-task-queue) {
          TASK_QUEUE_DATA_DIR = lib.mkDefault "${config.xdg.stateHome}/agent-task-queue";
        };
        # The queue only serialises agents that call it, as an MCP server. Goose started
        # from the desktop has no session variables, so the extension sets the directory.
        services.cadre.goose.extensions.agent-task-queue =
          lib.mkIf (cfg.goose.enable && stack ? agent-task-queue)
            {
              cmd = lib.mkDefault (lib.getExe stack.agent-task-queue);
              envs.TASK_QUEUE_DATA_DIR = lib.mkDefault config.home.sessionVariables.TASK_QUEUE_DATA_DIR;
            };
      })

      (lib.mkIf (cfg.desktop.enable && pkgs.stdenv.hostPlatform.isLinux) {
        home.packages = lib.mkIf (!hostInstalls "desktop") (
          lib.concatLists [
            (lib.optional (stack ? berd) stack.berd)
            (lib.optional (stack ? buzz-app) stack.buzz-app)
            # Goose's own desktop app; it reads the same config.yaml as the CLI.
            (lib.optional (
              pkgs ? goose-desktop && lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.goose-desktop
            ) pkgs.goose-desktop)
          ]
        );
        xdg.desktopEntries = lib.mkMerge [
          (lib.optionalAttrs (stack ? berd) {
            cadre-berd = {
              name = "Cadre (Berd)";
              comment = "Private AI teammates on desktop (Goose over local inference)";
              exec = "cadre gui";
              icon = "Berd";
              categories = [ "Development" ];
              terminal = false;
            };
          })
          (lib.optionalAttrs (stack ? buzz-app) {
            cadre-buzz = {
              name = "Cadre (Buzz)";
              comment = "Buzz team chat with autonomous Cadre AI teammates";
              exec = "cadre chat";
              icon = "Buzz";
              categories = [
                "Network"
                "Chat"
              ];
              terminal = false;
            };
          })
        ];
      })

      (lib.mkIf (cfg.node.enable && cfg.backend == "ollama") {
        services.ollama = {
          enable = lib.mkDefault true;
          package = lib.mkDefault cfg.package;
        };
        systemd.user.services.ollama.Install.WantedBy = lib.mkIf (!cfg.autoStart) (lib.mkForce [ ]);
        launchd.agents.ollama.config.RunAtLoad = lib.mkIf (!cfg.autoStart) (lib.mkForce false);
        launchd.agents.ollama.config.KeepAlive = lib.mkIf (!cfg.autoStart) (lib.mkForce false);
      })

      (lib.mkIf (cfg.node.enable && cfg.backend == "mesh" && pkgs.stdenv.hostPlatform.isLinux) {
        systemd.user.services.mesh-llm = {
          Unit = {
            Description = "MeshLLM node";
            After = [ "network-online.target" ];
          };
          Service = {
            ExecStart = "${node}";
            Restart = "on-failure";
            RestartSec = 5;
          };
          Install = lib.mkIf cfg.autoStart {
            WantedBy = [ "default.target" ];
          };
        };
      })

      (lib.mkIf (cfg.node.enable && cfg.backend == "mesh" && pkgs.stdenv.hostPlatform.isDarwin) {
        launchd.agents.mesh-llm = {
          enable = true;
          config = {
            ProgramArguments = [ "${node}" ];
            RunAtLoad = cfg.autoStart;
            KeepAlive = {
              Crashed = true;
            }
            # fail_fast exits non-zero on a failed startup load; restart then too. SuccessfulExit
            # implies RunAtLoad in launchd, so only set it when the node starts at login.
            // lib.optionalAttrs cfg.autoStart {
              SuccessfulExit = false;
            };
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/mesh-llm.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/mesh-llm.log";
          };
        };
      })
    ]
  );
}
