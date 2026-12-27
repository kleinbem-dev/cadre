# The module on a minimal NixOS system: it evaluates, and the system with the
# MeshLLM unit, declarative teammates, and ACP agent harnesses builds.
{ pkgs, module }:

let
  # Stub external C++/Rust/Go binaries (evaluated in `packages.*`) so headless module checks stay fast on CI runners.
  stubOverlay = final: _prev: {
    mesh-llm = (final.writeShellScriptBin "mesh-llm" "exit 0").overrideAttrs {
      meta = {
        mainProgram = "mesh-llm";
        platforms = final.lib.platforms.unix;
      };
    };
    berd = final.writeShellScriptBin "berd" "exit 0";
    goose-desktop = (final.writeShellScriptBin "goose-desktop" "exit 0").overrideAttrs {
      meta.platforms = [ "x86_64-linux" ];
    };
    buzz-app = final.writeShellScriptBin "buzz-app" "exit 0";
    buzz-cli = final.writeShellScriptBin "buzz" "exit 0";
    buzz-acp = final.writeShellScriptBin "buzz-acp" "exit 0";
    buzz-agent = final.writeShellScriptBin "buzz-agent" "exit 0";
    amp-acp = final.writeShellScriptBin "amp-acp" "exit 0";
    codex-acp = final.writeShellScriptBin "codex-acp" "exit 0";
    claude-agent-acp = final.writeShellScriptBin "claude-agent-acp" "exit 0";
    block-review = final.writeShellScriptBin "review" "exit 0";
    ai-rules = final.writeShellScriptBin "ai-rules" "exit 0";
    braindump = final.writeShellScriptBin "braindump" "exit 0";
    buzz-dev-mcp = final.writeShellScriptBin "buzz-dev-mcp" "exit 0";
    git-credential-nostr = final.writeShellScriptBin "git-credential-nostr" "exit 0";
    git-sign-nostr = final.writeShellScriptBin "git-sign-nostr" "exit 0";
    codecrucible = final.writeShellScriptBin "codecrucible" "exit 0";
    agent-task-queue = final.writeShellScriptBin "agent-task-queue" "exit 0";
    aittributor = final.writeShellScriptBin "aittributor" "exit 0";
  };

  nixos = pkgs.nixos {
    imports = [ module ];
    nixpkgs.overlays = [ stubOverlay ];
    services.cadre = {
      enable = true;
      models = [ "Qwen3-8B-Q4_K_M" ];
      joinFile = "/run/secrets/cadre-join";
      extraArgs = [ "--test-extra-arg" ];
      tools.enable = true;
      desktop.enable = true;
      agents = {
        reviewer = {
          name = "Cadre Reviewer";
          role = "Security & Diff Auditor";
          harness = "pi-acp";
          model = "Qwen3-Reviewer";
          systemPrompt = "Check every diff for regressions.";
          tools = [
            "git"
            "review"
          ];
        };
        autoHelper = {
          name = "Auto Helper";
        };
      };
      web = {
        enable = true;
        port = 8384;
        openFirewall = true;
        enableChatProxy = true;
      };
      buzz.agents = {
        helper = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-helper-key";
          respondTo = "allowlist";
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
          allowlist = [ "deadbeef" ];
          parallel = 3;
          heartbeat = {
            interval = 3600;
            prompt = "Check the open reviews.";
          };
          teamInstructions = "Keep replies short.";
          git = {
            name = "Cadre Helper";
            email = "helper@bots.example.com";
            signingKeyFile = "/run/secrets/helper-ssh-key";
          };
        };
        piBot = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-pi-key";
          harness = "pi-acp";
          sessionPolicy = "thread";
          systemPrompt = "Answer concisely in threads.";
          respondTo = "owner-only";
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        };
        nativeBot = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-native-key";
          harness = "buzz-agent";
          respondTo = "owner-only";
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        };
        ampBot = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-amp-key";
          environmentFile = "/run/secrets/buzz-amp.env";
          harness = "amp-acp";
          respondTo = "owner-only";
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        };
        codexBot = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-codex-key";
          harness = "codex-acp";
          model = "Qwen3-Coder";
          contextLimit = 65536;
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        };
        claudeBot = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-claude-key";
          environmentFile = "/run/secrets/buzz-claude.env";
          harness = "claude-agent-acp";
          model = "sonnet";
          owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        };
      };
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };
  unit = nixos.config.systemd.units."mesh-llm.service".unit;
  buzzUnit = nixos.config.systemd.units."cadre-buzz-helper.service".unit;
  piUnit = nixos.config.systemd.units."cadre-buzz-piBot.service".unit;
  nativeUnit = nixos.config.systemd.units."cadre-buzz-nativeBot.service".unit;
  ampUnit = nixos.config.systemd.units."cadre-buzz-ampBot.service".unit;
  codexUnit = nixos.config.systemd.units."cadre-buzz-codexBot.service".unit;
  claudeUnit = nixos.config.systemd.units."cadre-buzz-claudeBot.service".unit;
  webUnit = nixos.config.systemd.units."cadre-web.service".unit;
  agentsEtc = nixos.config.environment.etc."cadre/agents.json".source;

  nixosMissingAmpEnv = pkgs.nixos {
    imports = [ module ];
    nixpkgs.overlays = [ stubOverlay ];
    services.cadre = {
      enable = true;
      buzz.agents.badAmp = {
        relayUrl = "wss://buzz.example.com";
        privateKeyFile = "/run/secrets/buzz-amp-key";
        harness = "amp-acp";
        owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
      };
      buzz.agents.badClaude = {
        relayUrl = "wss://buzz.example.com";
        privateKeyFile = "/run/secrets/buzz-claude-key";
        harness = "claude-agent-acp";
        owner = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
      };
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };

  nixosOwnerWarning = pkgs.nixos {
    imports = [ module ];
    nixpkgs.overlays = [ stubOverlay ];
    services.cadre = {
      enable = true;
      buzz.agents.silent = {
        relayUrl = "wss://buzz.example.com";
        privateKeyFile = "/run/secrets/buzz-silent-key";
      };
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };

  nixosNoAuto = pkgs.nixos {
    imports = [ module ];
    nixpkgs.overlays = [ stubOverlay ];
    services.cadre = {
      enable = true;
      autoStart = false;
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };
  noAutoUnit = nixosNoAuto.config.systemd.units."mesh-llm.service".unit;

  nixosOllama = pkgs.nixos {
    imports = [ module ];
    services.cadre = {
      enable = true;
      backend = "ollama";
      models = [ "qwen2.5-coder" ];
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };

  nixosOllamaNoAuto = pkgs.nixos {
    imports = [ module ];
    services.cadre = {
      enable = true;
      backend = "ollama";
      models = [ "qwen2.5-coder" ];
      autoStart = false;
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };
  meshSettings =
    cadre:
    (pkgs.nixos {
      imports = [ module ];
      services.cadre = {
        enable = true;
      }
      // cadre;
      boot.loader.grub.enable = false;
      documentation.enable = false;
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
      system.stateVersion = "26.05";
    }).config.services.mesh-llm.settings;
  configWith =
    extra:
    (pkgs.nixos {
      imports = [
        module
        extra
      ];
      services.cadre.enable = true;
      boot.loader.grub.enable = false;
      documentation.enable = false;
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
      system.stateVersion = "26.05";
    }).config;
  stateDirs = extra: (configWith extra).services.cadre.stateDirectories;
  ollamaCfg =
    extra:
    configWith {
      imports = [ extra ];
      services.cadre.backend = "ollama";
    };
  ollamaPkgOf = extra: (ollamaCfg extra).services.ollama.package;
  ollamaStub = name: pkgs.writeShellScriptBin "ollama-${name}" "exit 0";
  # Startup models (via models or --model) get fail_fast; empty models still writes
  # version + models = [] so removing the last model clears any stale config.toml.
  cliModelSettings = meshSettings { extraArgs = [ "--model=Qwen3-4B-Q4_K_M" ]; };
  withModelsSettings = meshSettings { models = [ "Qwen3-8B-Q4_K_M" ]; };
  noStartupModelSettings = meshSettings { };

  ollamaNoAutoUnit = nixosOllamaNoAuto.config.systemd.units."ollama.service".unit;
  ollamaModelLoaderNoAutoUnit =
    nixosOllamaNoAuto.config.systemd.units."ollama-model-loader.service".unit;

  nixosOllamaEmptyNoAuto = pkgs.nixos {
    imports = [ module ];
    services.cadre = {
      enable = true;
      backend = "ollama";
      models = [ ];
      autoStart = false;
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };

  nixosOllamaDisabledNoAuto = pkgs.nixos {
    imports = [ module ];
    services = {
      ollama.enable = false;
      cadre = {
        enable = true;
        backend = "ollama";
        models = [ "qwen2.5-coder" ];
        autoStart = false;
      };
    };
    boot.loader.grub.enable = false;
    documentation.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
  };
in
assert
  cliModelSettings == {
    version = 1;
    models = [ ];
    runtime.startup_failure_policy = "fail_fast";
  };
assert
  withModelsSettings == {
    version = 1;
    models = [ { model = "Qwen3-8B-Q4_K_M"; } ];
    runtime.startup_failure_policy = "fail_fast";
  };
assert
  nixos.config.services.cadre.stateDirectories == [
    "/var/lib/private/mesh-llm"
    "/var/lib/private/cadre-buzz-ampBot"
    "/var/lib/private/cadre-buzz-claudeBot"
    "/var/lib/private/cadre-buzz-codexBot"
    "/var/lib/private/cadre-buzz-helper"
    "/var/lib/private/cadre-buzz-nativeBot"
    "/var/lib/private/cadre-buzz-piBot"
  ];
assert nixosOllama.config.services.cadre.stateDirectories == [ "/var/lib/private/ollama" ];
assert
  (stateDirs {
    services.cadre.backend = "ollama";
    services.ollama.modelsDir = "/srv/models";
  }) == [
    "/var/lib/private/ollama"
    "/srv/models"
  ];
assert
  (stateDirs {
    services.cadre.backend = "ollama";
    services.ollama = {
      home = "/srv/ollama";
      modelsDir = "/srv/ollama";
    };
  }) == [
    "/var/lib/private/ollama"
    "/srv/ollama"
  ];
assert (stateDirs { services.cadre.enable = pkgs.lib.mkForce false; }) == [ ];
assert
  noStartupModelSettings == {
    version = 1;
    models = [ ];
  };
# package follows the backend and reaches services.ollama; services.ollama.package still wins.
assert (ollamaPkgOf { }).drvPath == (ollamaCfg { }).nixpkgs.pkgs.ollama.drvPath;
assert (ollamaPkgOf { services.cadre.package = ollamaStub "cadre"; }).name == "ollama-cadre";
assert
  (ollamaPkgOf {
    services.cadre.package = ollamaStub "cadre";
    services.ollama.package = ollamaStub "direct";
  }).name == "ollama-direct";
pkgs.runCommand "cadre-module" { nativeBuildInputs = [ pkgs.jq ]; } ''
  grep -q 'MESH_LLM_JOIN_FILE=%d/join-token' ${unit}/mesh-llm.service
  grep -q 'LoadCredential=join-token:/run/secrets/cadre-join' ${unit}/mesh-llm.service
  grep -q -- '--test-extra-arg' ${unit}/mesh-llm.service
  grep -q 'WantedBy=multi-user.target' ${unit}/mesh-llm.service
  meshPre=$(sed -n 's/^ExecStartPre=//p' ${unit}/mesh-llm.service)
  meshConfig=$(grep -o '/nix/store/[^ ]*mesh-llm-config.toml' "$meshPre")
  grep -q 'startup_failure_policy = "fail_fast"' "$meshConfig"
  grep -q 'model = "Qwen3-8B-Q4_K_M"' "$meshConfig"
  noAutoMeshPre=$(sed -n 's/^ExecStartPre=//p' ${noAutoUnit}/mesh-llm.service)
  noAutoMeshConfig=$(grep -o '/nix/store/[^ ]*mesh-llm-config.toml' "$noAutoMeshPre")
  grep -q '^models = \[\]$' "$noAutoMeshConfig"
  grep -q '^version = 1$' "$noAutoMeshConfig"

  grep -q 'BUZZ_RELAY_URL=wss://buzz.example.com' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_AGENT_COMMAND=goose' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_AGENT_ARGS=acp' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_RESPOND_TO=allowlist' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_AGENT_OWNER=3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_RESPOND_TO_ALLOWLIST=deadbeef' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'LoadCredential=key:/run/secrets/buzz-helper-key' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'SystemCallFilter=@system-service' ${buzzUnit}/cadre-buzz-helper.service
  grep -q 'UMask=0077' ${buzzUnit}/cadre-buzz-helper.service
  # Parallel harnesses, heartbeat, team instructions, git identity with SSH signing
  helperSvc=${buzzUnit}/cadre-buzz-helper.service
  grep -q 'BUZZ_ACP_AGENTS=3' $helperSvc
  grep -q 'BUZZ_ACP_HEARTBEAT_INTERVAL=3600' $helperSvc
  grep -qx 'Check the open reviews.' "$(sed -n 's/.*BUZZ_ACP_HEARTBEAT_PROMPT_FILE=\([^"]*\)".*/\1/p' $helperSvc)"
  grep -q '"GIT_AUTHOR_NAME=Cadre Helper"' $helperSvc
  grep -q 'GIT_COMMITTER_EMAIL=helper@bots.example.com' $helperSvc
  for kv in GIT_CONFIG_COUNT=4 GIT_CONFIG_KEY_0=gpg.format GIT_CONFIG_VALUE_0=ssh \
    GIT_CONFIG_KEY_1=user.signingKey GIT_CONFIG_KEY_2=commit.gpgSign GIT_CONFIG_VALUE_2=true \
    GIT_CONFIG_KEY_3=tag.gpgSign GIT_CONFIG_VALUE_3=true; do
    grep -q "Environment=\"$kv\"" $helperSvc || { echo "missing $kv" >&2; exit 1; }
  done
  grep -q 'LoadCredential=git-signing-key:/run/secrets/helper-ssh-key' $helperSvc
  helperStart=$(sed -n 's/^ExecStart=\([^ ]*\).*/\1/p' $helperSvc)
  grep -q 'GIT_CONFIG_VALUE_1="$CREDENTIALS_DIRECTORY/git-signing-key"' "$helperStart"
  grep -qx 'export BUZZ_ACP_TEAM_INSTRUCTIONS' "$helperStart"
  teamFile=$(sed -n 's/^BUZZ_ACP_TEAM_INSTRUCTIONS=$(< \(.*\))$/\1/p' "$helperStart")
  grep -qx 'Keep replies short.' "$teamFile"
  grep -q '/bin/ssh-keygen\|openssh' $helperSvc
  # Defaults leave buzz-acp's own settings alone.
  for v in BUZZ_ACP_AGENTS BUZZ_ACP_HEARTBEAT GIT_CONFIG_COUNT GIT_AUTHOR_NAME; do
    if grep -q "$v" ${piUnit}/cadre-buzz-piBot.service; then echo "piBot got $v" >&2; exit 1; fi
  done

  # Non-goose ACP adapters: zero-arg stdio launch, Pi provider/settings files, Amp EnvironmentFile, and buzz-agent local OpenAI wiring
  grep -q 'BUZZ_ACP_AGENT_COMMAND=pi-acp' ${piUnit}/cadre-buzz-piBot.service
  grep -q 'Environment="BUZZ_ACP_AGENT_ARGS="' ${piUnit}/cadre-buzz-piBot.service
  grep -q 'BUZZ_ACP_MODEL=cadre/cadre' ${piUnit}/cadre-buzz-piBot.service
  grep -q 'BUZZ_ACP_SESSION_POLICY=thread' ${piUnit}/cadre-buzz-piBot.service
  grep -q 'BUZZ_ACP_SYSTEM_PROMPT_FILE=' ${piUnit}/cadre-buzz-piBot.service
  piStart=$(sed -n 's/^ExecStart=\([^ ]*\).*/\1/p' ${piUnit}/cadre-buzz-piBot.service)
  grep -q '\.pi/agent/models\.json' "$piStart"
  grep -q '\.pi/agent/settings\.json' "$piStart"
  grep -Eq '"openai-completions"' $(grep -o '/nix/store/[^ ]*pi-models.json' "$piStart")
  grep -Eq '"defaultProvider": *"cadre"' $(grep -o '/nix/store/[^ ]*pi-settings.json' "$piStart")

  grep -q 'BUZZ_ACP_AGENT_COMMAND=buzz-agent' ${nativeUnit}/cadre-buzz-nativeBot.service
  grep -q 'BUZZ_AGENT_PROVIDER=openai' ${nativeUnit}/cadre-buzz-nativeBot.service
  grep -q 'OPENAI_COMPAT_BASE_URL=http://127.0.0.1:9337/v1' ${nativeUnit}/cadre-buzz-nativeBot.service
  grep -q 'OPENAI_COMPAT_API=chat' ${nativeUnit}/cadre-buzz-nativeBot.service

  grep -q 'BUZZ_ACP_AGENT_COMMAND=amp-acp' ${ampUnit}/cadre-buzz-ampBot.service
  grep -q 'Environment="BUZZ_ACP_AGENT_ARGS="' ${ampUnit}/cadre-buzz-ampBot.service
  grep -q 'EnvironmentFile=/run/secrets/buzz-amp.env' ${ampUnit}/cadre-buzz-ampBot.service

  # codex-acp: model and local provider from config.toml, not BUZZ_ACP_MODEL
  grep -q 'BUZZ_ACP_AGENT_COMMAND=codex-acp' ${codexUnit}/cadre-buzz-codexBot.service
  if grep -q 'BUZZ_ACP_MODEL=' ${codexUnit}/cadre-buzz-codexBot.service; then echo "codex-acp got BUZZ_ACP_MODEL" >&2; exit 1; fi
  codexStart=$(sed -n 's/^ExecStart=\([^ ]*\).*/\1/p' ${codexUnit}/cadre-buzz-codexBot.service)
  grep -q '\.codex/config\.toml' "$codexStart"
  codexConfig=$(grep -o '/nix/store/[^ ]*codex-config.toml' "$codexStart")
  grep -q '^model = "Qwen3-Coder"' "$codexConfig"
  grep -q '^model_provider = "cadre"' "$codexConfig"
  grep -q 'base_url = "http://127.0.0.1:9337/v1"' "$codexConfig"
  grep -q 'wire_api = "responses"' "$codexConfig"
  codexCatalog=$(sed -n 's/^model_catalog_json = "\(.*\)"/\1/p' "$codexConfig")
  jq -e '.models[0] | .slug == "Qwen3-Coder" and .context_window == 65536 and (.base_instructions | length) > 1000' "$codexCatalog"

  grep -q 'BUZZ_ACP_AGENT_COMMAND=claude-agent-acp' ${claudeUnit}/cadre-buzz-claudeBot.service
  grep -q 'BUZZ_ACP_MODEL=sonnet' ${claudeUnit}/cadre-buzz-claudeBot.service
  grep -q 'EnvironmentFile=/run/secrets/buzz-claude.env' ${claudeUnit}/cadre-buzz-claudeBot.service
  grep -q 'DISABLE_AUTOUPDATER=1' ${claudeUnit}/cadre-buzz-claudeBot.service

  grep -q 'server.py' ${webUnit}/cadre-web.service
  grep -q '8384' ${webUnit}/cadre-web.service
  grep -q -- '--agents-file=' ${webUnit}/cadre-web.service
  grep -q -- '--enable-chat-proxy' ${webUnit}/cadre-web.service
  grep -q 'goose' ${webUnit}/cadre-web.service
  grep -q 'pi-acp' ${webUnit}/cadre-web.service
  grep -q 'DynamicUser=true' ${webUnit}/cadre-web.service
  grep -q 'UMask=0077' ${webUnit}/cadre-web.service

  grep -Eq '"handle": *"@reviewer"' ${agentsEtc}
  grep -Eq '"harness": *"pi-acp"' ${agentsEtc}
  grep -Eq '"model": *"Qwen3-Reviewer"' ${agentsEtc}
  grep -Eq '"model": *""' ${agentsEtc}

  test "${
    if
      pkgs.lib.all
        (
          harness:
          builtins.any (
            a:
            !a.assertion && pkgs.lib.hasInfix "environmentFile" a.message && pkgs.lib.hasInfix harness a.message
          ) nixosMissingAmpEnv.config.assertions
        )
        [
          "amp-acp"
          "claude-agent-acp"
        ]
    then
      "1"
    else
      "0"
  }" = "1"

  test "${
    if (builtins.elem 8384 nixos.config.networking.firewall.allowedTCPPorts) then "1" else "0"
  }" = "1"
  test "${if nixos.config.warnings == [ ] then "1" else "0"}" = "1"
  test "${if nixosOwnerWarning.config.warnings != [ ] then "1" else "0"}" = "1"
  test -x ${nixos.config.system.path}/bin/cadre
  test "$(${nixos.config.system.path}/bin/cadre --version)" = "cadre 0.1.0"
  test -x ${nixos.config.system.path}/bin/goose
  test -x ${nixos.config.system.path}/bin/pi-acp
  test -x ${nixos.config.system.path}/bin/review
  test -x ${nixos.config.system.path}/bin/braindump
  test -x ${nixos.config.system.path}/bin/buzz-dev-mcp
  test -x ${nixos.config.system.path}/bin/git-credential-nostr
  test -x ${nixos.config.system.path}/bin/git-sign-nostr
  test -x ${nixos.config.system.path}/bin/codecrucible
  test -x ${nixos.config.system.path}/bin/agent-task-queue
  test -x ${nixos.config.system.path}/bin/aittributor
  test -x ${nixos.config.system.path}/bin/berd
  # Only where nixpkgs builds it (x86_64-linux).
  ${
    if pkgs.stdenv.hostPlatform.system == "x86_64-linux" then "test -x" else "test ! -e"
  } ${nixos.config.system.path}/bin/goose-desktop
  grep -q GOOSE_TELEMETRY_OFF ${nixos.config.system.build.setEnvironment}
  grep -q 'TASK_QUEUE_DATA_DIR="$HOME/.local/state/agent-task-queue"' ${nixos.config.system.build.setEnvironment}

  # autoStart = false: no WantedBy in unit
  if grep -q 'WantedBy=' ${noAutoUnit}/mesh-llm.service; then
    echo "Expected no WantedBy in mesh-llm service when autoStart is false" >&2
    exit 1
  fi

  # Ollama backend: enables services.ollama, no mesh-llm unit or mesh-llm binary in wrapper
  test "${if nixosOllama.config.services.ollama.enable then "1" else "0"}" = "1"
  test "${if (nixosOllama.config.services.mesh-llm.enable or false) then "1" else "0"}" = "0"
  if grep -q 'mesh-llm' ${nixosOllama.config.system.path}/bin/cadre; then
    echo "Expected Ollama-only cadre wrapper not to pull mesh-llm" >&2
    exit 1
  fi

  # Ollama backend with autoStart = false: no WantedBy in ollama; model loader stays attached to ollama.service only
  if grep -q 'WantedBy=' ${ollamaNoAutoUnit}/ollama.service; then
    echo "Expected no WantedBy in ollama service when autoStart is false" >&2
    exit 1
  fi
  grep -q '^WantedBy=ollama.service$' ${ollamaModelLoaderNoAutoUnit}/ollama-model-loader.service
  if grep -q 'multi-user.target' ${ollamaModelLoaderNoAutoUnit}/ollama-model-loader.service; then
    echo "Expected no multi-user.target WantedBy in ollama-model-loader service when autoStart is false" >&2
    exit 1
  fi
  test "${
    if (nixosOllamaEmptyNoAuto.config.systemd.units ? "ollama-model-loader.service") then "1" else "0"
  }" = "0"
  test "${
    if (nixosOllamaDisabledNoAuto.config.systemd.units ? "ollama.service") then "1" else "0"
  }" = "0"
  test "${
    if (nixosOllamaDisabledNoAuto.config.systemd.units ? "ollama-model-loader.service") then
      "1"
    else
      "0"
  }" = "0"
  touch $out
''
