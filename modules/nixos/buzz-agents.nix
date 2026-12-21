# services.cadre.buzz: ACP agents as members of a Buzz team chat.
#
# Each agent is a buzz-acp bridge on the relay: it listens for @mentions,
# prompts the configured ACP harness, and posts replies in the channel. goose,
# buzz-agent, pi-acp and codex-acp use local inference; amp-acp and
# claude-agent-acp use their vendor's cloud models with an API key.
#
# An agent needs its own Nostr key, registered as a member of the relay:
#   buzz-admin generate-key   → the secret key into `privateKeyFile`
#   buzz-admin add-member --pubkey <public key>
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.cadre;
  agentsLib = import ../shared/agents.nix { inherit lib; };

  baseUrl =
    if cfg.backend == "ollama" then "http://127.0.0.1:11434/v1" else "http://127.0.0.1:9337/v1";

  harnessPkgFor =
    h:
    {
      goose = pkgs.goose-cli;
      buzz-agent = pkgs.buzz-agent or null;
      pi-acp = pkgs.pi-acp or null;
      amp-acp = pkgs.amp-acp or null;
      codex-acp = pkgs.codex-acp or null;
      claude-agent-acp = pkgs.claude-agent-acp or null;
    }
    .${h};

  agentProvider =
    agent:
    (pkgs.formats.json { }).generate "cadre.json" {
      name = "cadre";
      display_name = "cadre local inference";
      description = "Local inference via ${cfg.backend}";
      engine = "openai";
      base_url = baseUrl;
      api_key_env = "";
      requires_auth = false;
      supports_streaming = true;
      timeout_seconds = 600;
      models = [
        {
          name = agent.model;
          context_limit = agent.contextLimit;
        }
      ]
      ++ lib.optional (agent.model != "cadre") {
        name = "cadre";
        context_limit = agent.contextLimit;
      };
    };

  piModelsConfig =
    agent:
    (pkgs.formats.json { }).generate "pi-models.json" {
      providers.cadre = {
        inherit baseUrl;
        api = "openai-completions";
        apiKey = "cadre-local";
        models = [
          { id = agent.model; }
        ]
        ++ lib.optional (agent.model != "cadre") {
          id = "cadre";
        };
      };
    };

  piSettingsConfig =
    agent:
    (pkgs.formats.json { }).generate "pi-settings.json" {
      defaultProvider = "cadre";
      defaultModel = agent.model;
      quietStartup = true;
    };

  # Codex warns in every reply about a model missing from its catalogue, so the
  # agent's model gets an entry with Codex's own instructions for unknown models
  # (no-link: by design, the catalogue lists only OpenAI's models).
  codexCatalog =
    agent:
    pkgs.runCommand "codex-models.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
      jq -n --rawfile base ${pkgs.codex.src}/codex-rs/models-manager/prompt.md \
        --arg model ${lib.escapeShellArg agent.model} --argjson ctx ${toString agent.contextLimit} '
        {models: [{
          slug: $model, display_name: $model, description: null, base_instructions: $base,
          supported_reasoning_levels: [], shell_type: "unified_exec", visibility: "list",
          supported_in_api: true, priority: 1, availability_nux: null, upgrade: null,
          support_verbosity: false, default_verbosity: null, apply_patch_tool_type: null,
          truncation_policy: {mode: "bytes", limit: 10000}, experimental_supported_tools: [],
          context_window: $ctx, max_context_window: $ctx
        }]}' >"$out"
    '';

  codexConfig =
    agent:
    (pkgs.formats.toml { }).generate "codex-config.toml" {
      inherit (agent) model;
      model_provider = "cadre";
      model_catalog_json = "${codexCatalog agent}";
      # No human approves tool calls in a chat; the unit is the sandbox.
      approval_policy = "never";
      sandbox_mode = "danger-full-access";
      check_for_update_on_startup = false;
      analytics.enabled = false;
      model_providers.cadre = {
        name = "cadre local inference";
        base_url = baseUrl;
        wire_api = "responses";
      };
    };

  agentModule = {
    options = {
      relayUrl = lib.mkOption {
        type = lib.types.str;
        example = "wss://buzz.example.com";
        description = "WebSocket URL of the Buzz relay.";
      };

      privateKeyFile = lib.mkOption {
        type = lib.types.externalPath;
        example = "/run/secrets/buzz-agent-key";
        description = ''
          File with the agent's Nostr secret key (`nsec1…` or hex). This MUST be a
          dedicated, throwaway identity for this bot, never your personal Nostr key.
          Because the ACP agent runs autonomously inside the service sandbox,
          tools executed by the agent share its user environment and could read the key.
        '';
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.externalPath;
        default = null;
        example = "/run/secrets/buzz-amp.env";
        description = ''
          Optional systemd `EnvironmentFile` supplying harness credentials
          (required with `AMP_API_KEY` when `harness = "amp-acp"`, and with
          `ANTHROPIC_API_KEY` when `harness = "claude-agent-acp"`).
        '';
      };

      harness = lib.mkOption {
        type = lib.types.enum agentsLib.harnesses;
        default = "goose";
        description = ''
          ACP agent binary spawned by `buzz-acp`: `goose` (`goose acp`),
          `buzz-agent`, `pi-acp`, `codex-acp` (all on local inference), or
          `amp-acp` and `claude-agent-acp` (cloud models, with an API key in
          `environmentFile`).
        '';
      };

      model = lib.mkOption {
        type = lib.types.str;
        default = if cfg.backend == "ollama" then "qwen2.5-coder" else "cadre";
        defaultText = lib.literalExpression ''if config.services.cadre.backend == "ollama" then "qwen2.5-coder" else "cadre"'';
        description = ''
          Model requested for ACP turns: with MeshLLM, "cadre" lets the backend pick;
          with Ollama, must match a model served by Ollama (defaults to "qwen2.5-coder").
          With `claude-agent-acp`, a Claude model the adapter offers (such as "sonnet");
          `buzz-acp` keeps the adapter's default for a model it doesn't offer.
        '';
      };

      contextLimit = lib.mkOption {
        type = lib.types.ints.positive;
        default = 32768;
        description = "Context limit in tokens exposed to Goose and Codex for compaction planning.";
      };

      systemPrompt = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional persona system prompt injected via `BUZZ_ACP_SYSTEM_PROMPT_FILE`.";
      };

      sessionPolicy = lib.mkOption {
        type = lib.types.enum [
          "channel"
          "thread"
        ];
        default = "channel";
        description = ''
          ACP session scoping in channels (`channel` shares one session per channel;
          `thread` isolates each canonical channel thread).
        '';
      };

      owner = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d";
        description = ''
          Your hex public key. The agent answers its owner, and only its owner
          by default: without one it answers nobody.
        '';
      };

      respondTo = lib.mkOption {
        type = lib.types.enum [
          "owner-only"
          "allowlist"
          "anyone"
          "nobody"
        ];
        default = "owner-only";
        description = ''
          Whose messages the agent answers (buzz-acp's author gate).
          Defaults to `owner-only`. Warning: with `anyone` or `allowlist`, accepted
          chat members can prompt the agent into executing tools without human approval,
          and the service has network access and holds the agent's Nostr key.
        '';
      };

      allowlist = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Hex public keys the agent answers besides its owner, with `respondTo = \"allowlist\"`.";
      };

      parallel = lib.mkOption {
        type = lib.types.ints.between 1 32;
        default = 1;
        description = "Harness processes buzz-acp runs at once, so several channels or threads get answers in parallel.";
      };

      heartbeat = {
        interval = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 0;
          example = 3600;
          description = "Seconds between prompts the agent gets unasked, to check on its work. 0 turns it off.";
        };
        prompt = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "Check the open review requests and report anything stuck.";
          description = "What the heartbeat asks; `null` keeps buzz-acp's own prompt.";
        };
      };

      teamInstructions = lib.mkOption {
        type = lib.types.nullOr lib.types.lines;
        default = null;
        description = "Instructions shared by the team, layered after the agent's own and before its memory.";
      };

      git = {
        name = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "Cadre Reviewer";
          description = "Author and committer name of the agent's commits.";
        };
        email = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "reviewer@bots.example.com";
          description = "Author and committer email of the agent's commits.";
        };
        signingKeyFile = lib.mkOption {
          type = lib.types.nullOr lib.types.externalPath;
          default = null;
          example = "/run/secrets/reviewer-ssh-signing-key";
          description = ''
            SSH private key the agent signs its commits and tags with. Like
            `privateKeyFile`, the agent can read it: use a key only this bot has.
          '';
        };
      };
    };
  };

  agentService =
    name: agent:
    let
      harnessPkg = harnessPkgFor agent.harness;
      promptFile = pkgs.writeText "cadre-buzz-${name}-prompt.md" (agent.systemPrompt or "");
    in
    lib.nameValuePair "cadre-buzz-${name}" {
      description = "Cadre agent ${name} (${agent.harness} in Buzz via ${cfg.backend})";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
      ]
      ++ lib.optional (cfg.backend == "mesh") "mesh-llm.service"
      ++ lib.optional (cfg.backend == "ollama") "ollama.service";
      path =
        lib.optional (harnessPkg != null) harnessPkg
        ++ [
          pkgs.buzz-cli
          pkgs.git
          pkgs.coreutils
        ]
        # git signs with ssh-keygen.
        ++ lib.optional (agent.git.signingKeyFile != null) pkgs.openssh;
      environment = {
        HOME = "/var/lib/cadre-buzz-${name}";
        BUZZ_RELAY_URL = agent.relayUrl;
        BUZZ_ACP_AGENT_COMMAND = agent.harness;
        # Non-goose ACP adapters read NDJSON directly on stdio without an `acp` subcommand.
        BUZZ_ACP_AGENT_ARGS = if agent.harness == "goose" then "acp" else "";
        BUZZ_ACP_SESSION_POLICY = agent.sessionPolicy;
        BUZZ_ACP_RESPOND_TO = agent.respondTo;
        GOOSE_TELEMETRY_OFF = "1";
      }
      # codex-acp lists only OpenAI's models, so its model comes from config.toml.
      // lib.optionalAttrs (agent.harness != "codex-acp") {
        BUZZ_ACP_MODEL = if agent.harness == "pi-acp" then "cadre/${agent.model}" else agent.model;
      }
      // lib.optionalAttrs (agent.harness == "claude-agent-acp") {
        DISABLE_AUTOUPDATER = "1";
        CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
      }
      // lib.optionalAttrs (agent.harness == "goose") {
        GOOSE_PROVIDER = "cadre";
        GOOSE_MODEL = agent.model;
        # No human approves tool calls in a chat; the unit is the sandbox.
        GOOSE_MODE = "auto";
      }
      // lib.optionalAttrs (agent.harness == "buzz-agent") {
        BUZZ_AGENT_PROVIDER = "openai";
        OPENAI_COMPAT_BASE_URL = baseUrl;
        OPENAI_COMPAT_API = "chat";
        OPENAI_COMPAT_API_KEY = "cadre-local";
        BUZZ_AGENT_MODEL = agent.model;
      }
      // lib.optionalAttrs (agent.systemPrompt != null) {
        BUZZ_ACP_SYSTEM_PROMPT_FILE = "${promptFile}";
      }
      // lib.optionalAttrs (agent.owner != null) {
        BUZZ_ACP_AGENT_OWNER = agent.owner;
      }
      // lib.optionalAttrs (agent.allowlist != [ ]) {
        BUZZ_ACP_RESPOND_TO_ALLOWLIST = lib.concatStringsSep "," agent.allowlist;
      }
      // lib.optionalAttrs (agent.parallel != 1) {
        BUZZ_ACP_AGENTS = toString agent.parallel;
      }
      // lib.optionalAttrs (agent.heartbeat.interval != 0) {
        BUZZ_ACP_HEARTBEAT_INTERVAL = toString agent.heartbeat.interval;
      }
      // lib.optionalAttrs (agent.heartbeat.prompt != null) {
        BUZZ_ACP_HEARTBEAT_PROMPT_FILE = "${pkgs.writeText "cadre-buzz-${name}-heartbeat.md" agent.heartbeat.prompt}";
      }
      // lib.optionalAttrs (agent.git.name != null) {
        GIT_AUTHOR_NAME = agent.git.name;
        GIT_COMMITTER_NAME = agent.git.name;
      }
      // lib.optionalAttrs (agent.git.email != null) {
        GIT_AUTHOR_EMAIL = agent.git.email;
        GIT_COMMITTER_EMAIL = agent.git.email;
      }
      // lib.optionalAttrs (agent.git.signingKeyFile != null) {
        GIT_CONFIG_COUNT = "4";
        GIT_CONFIG_KEY_0 = "gpg.format";
        GIT_CONFIG_VALUE_0 = "ssh";
        GIT_CONFIG_KEY_1 = "user.signingKey";
        GIT_CONFIG_KEY_2 = "commit.gpgSign";
        GIT_CONFIG_VALUE_2 = "true";
        GIT_CONFIG_KEY_3 = "tag.gpgSign";
        GIT_CONFIG_VALUE_3 = "true";
      };
      script = ''
        ${lib.optionalString (agent.harness == "goose") ''
          install -D -m 0644 ${agentProvider agent} "$HOME/.config/goose/custom_providers/cadre.json"
        ''}
        ${lib.optionalString (agent.harness == "codex-acp") ''
          install -D -m 0644 ${codexConfig agent} "$HOME/.codex/config.toml"
        ''}
        ${lib.optionalString (agent.harness == "pi-acp") ''
          install -D -m 0644 ${piModelsConfig agent} "$HOME/.pi/agent/models.json"
          install -D -m 0644 ${piSettingsConfig agent} "$HOME/.pi/agent/settings.json"
        ''}
        ${lib.optionalString (agent.teamInstructions != null) ''
          BUZZ_ACP_TEAM_INSTRUCTIONS=$(< ${pkgs.writeText "cadre-buzz-${name}-team.md" agent.teamInstructions})
          export BUZZ_ACP_TEAM_INSTRUCTIONS
        ''}
        ${lib.optionalString (agent.git.signingKeyFile != null) ''
          export GIT_CONFIG_VALUE_1="$CREDENTIALS_DIRECTORY/git-signing-key"
        ''}
        BUZZ_PRIVATE_KEY=$(< "$CREDENTIALS_DIRECTORY/key")
        export BUZZ_PRIVATE_KEY
        unset CREDENTIALS_DIRECTORY
        exec ${lib.getExe' pkgs.buzz-acp "buzz-acp"}
      '';
      serviceConfig = {
        LoadCredential = [
          "key:${agent.privateKeyFile}"
        ]
        ++ lib.optional (agent.git.signingKeyFile != null) "git-signing-key:${agent.git.signingKeyFile}";
        DynamicUser = true;
        StateDirectory = "cadre-buzz-${name}";
        WorkingDirectory = "/var/lib/cadre-buzz-${name}";
        Restart = "on-failure";
        RestartSec = 10;

        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
        UMask = "0077";
      }
      // lib.optionalAttrs (agent.environmentFile != null) {
        EnvironmentFile = agent.environmentFile;
      };
    };
in
{
  options.services.cadre.buzz.agents = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule agentModule);
    default = { };
    example = lib.literalExpression ''
      {
        helper = {
          relayUrl = "wss://buzz.example.com";
          privateKeyFile = "/run/secrets/buzz-helper-key";
          harness = "goose";
        };
      }
    '';
    description = ''
      ACP agents as members of a Buzz relay, one buzz-acp harness each, all
      backed by this node's local inference (MeshLLM or Ollama).
    '';
  };

  config = lib.mkIf (cfg.enable && cfg.buzz.agents != { }) {
    assertions =
      (lib.mapAttrsToList (name: _: {
        assertion = builtins.match "^[a-zA-Z0-9_-]+$" name != null;
        message = "services.cadre.buzz.agents name '${name}' must match ^[a-zA-Z0-9_-]+$";
      }) cfg.buzz.agents)
      ++ (lib.mapAttrsToList (name: agent: {
        assertion = harnessPkgFor agent.harness != null;
        message = "services.cadre.buzz.agents.${name}: harness package '${agent.harness}' is unavailable (for unfree harnesses such as 'amp-acp' and 'claude-agent-acp', enable allowUnfree).";
      }) cfg.buzz.agents)
      ++ (lib.mapAttrsToList (name: agent: {
        assertion = agent.harness != "amp-acp" || agent.environmentFile != null;
        message = "services.cadre.buzz.agents.${name}: harness = \"amp-acp\" requires environmentFile (with AMP_API_KEY) because amp-acp authenticates against Amp rather than the local inference endpoint.";
      }) cfg.buzz.agents)
      ++ (lib.mapAttrsToList (name: agent: {
        assertion = agent.harness != "claude-agent-acp" || agent.environmentFile != null;
        message = "services.cadre.buzz.agents.${name}: harness = \"claude-agent-acp\" requires environmentFile (with ANTHROPIC_API_KEY) because Claude models run on Anthropic's API, not the local inference endpoint.";
      }) cfg.buzz.agents);

    warnings = lib.concatLists (
      lib.mapAttrsToList (
        name: agent:
        lib.optional (agent.respondTo == "owner-only" && agent.owner == null)
          "services.cadre.buzz.agents.${name} has respondTo = \"owner-only\" with owner = null; the agent will ignore all messages."
      ) cfg.buzz.agents
    );

    systemd.services = lib.mapAttrs' agentService cfg.buzz.agents;
  };
}
