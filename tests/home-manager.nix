# The home-manager module in a user's configuration: the user service,
# declarative teammates, and builder tools build cleanly.
{
  pkgs,
  home-manager,
  module,
}:

let
  inherit (pkgs) lib;
  # Stub external C++/Rust/Go binaries (evaluated in `packages.*`) so headless HM checks stay fast on CI runners;
  # leave `pi-acp`, `amp-acp` and `codex-acp` unstubbed so `packages` and `legacyPackages` wiring is exercised end-to-end.
  testPkgs = pkgs.extend (
    final: _prev: {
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
      block-review = final.writeShellScriptBin "review" "exit 0";
      ai-rules = final.writeShellScriptBin "ai-rules" "exit 0";
      braindump = final.writeShellScriptBin "braindump" "exit 0";
      buzz-dev-mcp = final.writeShellScriptBin "buzz-dev-mcp" "exit 0";
      git-credential-nostr = final.writeShellScriptBin "git-credential-nostr" "exit 0";
      git-sign-nostr = final.writeShellScriptBin "git-sign-nostr" "exit 0";
      codecrucible = final.writeShellScriptBin "codecrucible" "exit 0";
      agent-task-queue = final.writeShellScriptBin "agent-task-queue" "exit 0";
      aittributor = final.writeShellScriptBin "aittributor" "exit 0";
    }
  );

  home = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    modules = [
      module
      {
        home = {
          username = "alice";
          homeDirectory = "/home/alice";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          tools.enable = true;
          desktop.enable = true;
          models = [ "Qwen3-8B-Q4_K_M" ];
          joinFile = "/run/user/1000/cadre-join";
          extraArgs = [ "--hm-extra-flag" ];
          goose = {
            contextLimit = 65536;
            hints = "Prefer small commits.";
            permissions = {
              developer__shell = "ask_before";
              github__delete_repository = "never_allow";
            };
            serve = {
              enable = true;
              secretKeyFile = "/run/user/1000/goose-key";
              enableScheduler = true;
            };
            jobs.report = {
              recipe = "daily-report";
              schedule = "Mon..Fri 08:30";
              params.team = "core";
              params.zone = "100%";
              workingDirectory = "/home/alice/src";
            };
            jobs.local = {
              recipe = ./home-manager.nix;
              schedule = "daily";
            };
            settings.active_provider = "cadre";
            extensions.buzz = {
              cmd = "buzz-dev-mcp";
              envs.BUZZ_RELAY_URL = "wss://buzz.example.com";
            };
          };
          agents = {
            reviewer = {
              name = "Cadre Reviewer";
              harness = "pi-acp";
              model = "Qwen3-Reviewer";
              tools = [ "review" ];
            };
            amp = {
              name = "Amp Helper";
              harness = "amp-acp";
            };
            coder = {
              name = "Codex Coder";
              harness = "codex-acp";
            };
            planner = {
              name = "Cadre Planner";
              role = "Planner";
              description = "Breaks work into steps.";
              model = "Qwen3-Planner";
            };
            writer = {
              role = "Writer";
              systemPrompt = "Write short, plain docs.";
            };
          };
        };
      }
    ];
  };
  files = home.activationPackage;

  homeOllama = home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      module
      {
        home = {
          username = "bob";
          homeDirectory = "/home/bob";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          backend = "ollama";
          package = testPkgs.writeShellScriptBin "ollama-from-cadre" "exit 0";
        };
      }
    ];
  };
  filesOllama = homeOllama.activationPackage;

  homeOllamaNoAutoStart = home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      module
      {
        home = {
          username = "carol";
          homeDirectory = "/home/carol";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          backend = "ollama";
          autoStart = false;
        };
      }
    ];
  };
  filesOllamaNoAutoStart = homeOllamaNoAutoStart.activationPackage;

  # node.enable = false: a client of a node something else runs (NixOS services.cadre).
  clientOf =
    backend:
    (home-manager.lib.homeManagerConfiguration {
      pkgs = testPkgs;
      modules = [
        module
        {
          home = {
            username = "erin";
            homeDirectory = "/home/erin";
            stateVersion = "26.05";
          };
          services.cadre = {
            enable = true;
            inherit backend;
            node.enable = false;
          };
        }
      ];
    }).activationPackage;
  filesClient = clientOf "mesh";
  filesClientOllama = clientOf "ollama";

  # A user on a NixOS host whose services.cadre runs the node and installs goose and the tools.
  homeOnHost = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    extraSpecialArgs.osConfig.services.cadre = {
      enable = true;
      backend = "ollama";
      package = testPkgs.hello;
      models = [ "HostModel" ];
      goose.enable = true;
      tools.enable = true;
      desktop.enable = false;
    };
    modules = [
      module
      {
        home = {
          username = "frank";
          homeDirectory = "/home/frank";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          agents.helper.harness = "goose";
          tools.enable = true;
          desktop.enable = true;
        };
      }
    ];
  };
  filesOnHost = homeOnHost.activationPackage;
  onHost = homeOnHost.config.services.cadre;

  # programs.mcp.servers shared with goose: local, remote, file-backed secret, switched off.
  homeMcp = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    modules = [
      module
      {
        home = {
          username = "grace";
          homeDirectory = "/home/grace";
          stateVersion = "26.05";
        };
        programs.mcp = {
          enable = true;
          servers = {
            local = {
              command = "local-mcp";
              args = [ "--stdio" ];
              env.PLAIN = "1";
            };
            secret = {
              command = "secret-mcp";
              args = [ "serve" ];
              env.TOKEN.file = "/run/secrets/token";
            };
            remote = {
              url = "https://mcp.example.com/mcp";
              headers = {
                X-Team = "cadre";
                Authorization = "Bearer {env:MCP_TOKEN}";
              };
            };
            off = {
              command = "off-mcp";
              enabled = false;
            };
            both.command = "from-mcp";
          };
        };
        services.cadre = {
          enable = true;
          goose = {
            enableMcpIntegration = true;
            extensions.both.cmd = "from-cadre";
          };
        };
      }
    ];
  };
  filesMcp = homeMcp.activationPackage;

  moduleWithoutLegacy = import ../modules/home-manager/cadre.nix {
    packages.${pkgs.stdenv.hostPlatform.system} = {
      cadre = pkgs.callPackage ../package.nix { mesh-llm = null; };
      inherit (pkgs) goose-cli;
      mesh-llm = pkgs.hello;
    };
    legacyPackages = { };
  };

  hmServeWithoutKey = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    modules = [
      module
      {
        home = {
          username = "heidi";
          homeDirectory = "/home/heidi";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          goose.serve.enable = true;
        };
      }
    ];
  };

  hmBadJob = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    modules = [
      module
      {
        home = {
          username = "ivan";
          homeDirectory = "/home/ivan";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          goose.jobs."two words" = {
            recipe = "r";
            schedule = "daily";
          };
        };
      }
    ];
  };

  hmJobWithoutGoose = home-manager.lib.homeManagerConfiguration {
    pkgs = testPkgs;
    modules = [
      module
      {
        home = {
          username = "judy";
          homeDirectory = "/home/judy";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          goose = {
            enable = false;
            jobs.ok = {
              recipe = "r";
              schedule = "daily";
            };
          };
        };
      }
    ];
  };

  hmMissingHarness = home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      moduleWithoutLegacy
      {
        home = {
          username = "dave";
          homeDirectory = "/home/dave";
          stateVersion = "26.05";
        };
        services.cadre = {
          enable = true;
          backend = "ollama";
          agents.missing.harness = "amp-acp";
        };
      }
    ];
  };
  checkTools = [
    pkgs.yq-go
    pkgs.jq
  ];
in
pkgs.runCommand "cadre-home-manager" { nativeBuildInputs = checkTools; } ''
  unit=${files}/home-files/.config/systemd/user/mesh-llm.service
  grep -q 'WantedBy=default.target' $unit
  node=$(sed -n 's/^ExecStart=//p' $unit)
  grep -q 'set -euo pipefail' $node
  grep -q -- '--join-file /run/user/1000/cadre-join' $node
  grep -q -- '--hm-extra-flag' $node
  grep -q 'Qwen3-8B-Q4_K_M' $(grep -o '/nix/store/[^ ]*mesh-llm-config.toml' $node)
  grep -q 'startup_failure_policy = "fail_fast"' $(grep -o '/nix/store/[^ ]*mesh-llm-config.toml' $node)
  test -x ${files}/home-path/bin/cadre
  # Verify our `cadre` CLI is installed, never nixpkgs' Ruby gem `cadre-1.0.4`.
  test "$(${files}/home-path/bin/cadre --version)" = "cadre 0.1.0"
  test -x ${files}/home-path/bin/goose
  test -x ${files}/home-path/bin/pi-acp
  test -x ${files}/home-path/bin/amp-acp
  test -x ${files}/home-path/bin/codex-acp
  test -x ${files}/home-path/bin/review
  test -x ${files}/home-path/bin/braindump
  test -x ${files}/home-path/bin/buzz-dev-mcp
  test -x ${files}/home-path/bin/git-credential-nostr
  test -x ${files}/home-path/bin/git-sign-nostr
  test -x ${files}/home-path/bin/codecrucible
  test -x ${files}/home-path/bin/agent-task-queue
  test -x ${files}/home-path/bin/aittributor
  ${
    if lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.nono then "test -x" else "test ! -e"
  } ${files}/home-path/bin/nono
  test -x ${files}/home-path/bin/berd
  # Only where nixpkgs builds it (x86_64-linux).
  ${
    if pkgs.stdenv.hostPlatform.system == "x86_64-linux" then "test -x" else "test ! -e"
  } ${files}/home-path/bin/goose-desktop
  test -f ${files}/home-path/share/applications/cadre-berd.desktop
  test -f ${files}/home-path/share/applications/cadre-buzz.desktop
  # Icon names are case-sensitive: the packages ship Berd.png and Buzz.png.
  grep -qx 'Icon=Berd' ${files}/home-path/share/applications/cadre-berd.desktop
  grep -qx 'Icon=Buzz' ${files}/home-path/share/applications/cadre-buzz.desktop
  grep -q "GOOSE_TELEMETRY_OFF=\"1\"" ${files}/home-path/etc/profile.d/hm-session-vars.sh
  grep -q "TASK_QUEUE_DATA_DIR=.*/.local/state/agent-task-queue" ${files}/home-path/etc/profile.d/hm-session-vars.sh

  # Declarative teammates written to ~/.config/cadre/agents.json
  test -f ${files}/home-files/.config/cadre/agents.json
  grep -q '@reviewer' ${files}/home-files/.config/cadre/agents.json
  grep -q 'pi-acp' ${files}/home-files/.config/cadre/agents.json
  grep -q 'amp-acp' ${files}/home-files/.config/cadre/agents.json
  grep -Eq '"model": *"Qwen3-Reviewer"' ${files}/home-files/.config/cadre/agents.json
  grep -Eq '"model": *""' ${files}/home-files/.config/cadre/agents.json

  test "${if !(builtins.tryEval hmMissingHarness).success then "1" else "0"}" = "1"
  test "${
    if !(builtins.tryEval hmServeWithoutKey.activationPackage.drvPath).success then "1" else "0"
  }" = "1"
  test "${if !(builtins.tryEval hmBadJob.activationPackage.drvPath).success then "1" else "0"}" = "1"
  test "${
    if !(builtins.tryEval hmJobWithoutGoose.activationPackage.drvPath).success then "1" else "0"
  }" = "1"

  # goose serve as a user service; the key is read from its file at start.
  serveUnit=${files}/home-files/.config/systemd/user/cadre-goose-serve.service
  grep -q 'WantedBy=default.target' $serveUnit
  grep -qx 'After=mesh-llm.service' $serveUnit
  grep -q 'Environment=.*GOOSE_TELEMETRY_OFF=1' $serveUnit
  serve=$(sed -n 's/^ExecStart=//p' $serveUnit)
  grep -q '/run/user/1000/goose-key' $serve
  grep -q "serve --host 127.0.0.1 --port 3284 --enable-scheduler" $serve

  # Recipe jobs: a timer and a oneshot service each.
  grep -q 'OnCalendar=Mon..Fri 08:30' ${files}/home-files/.config/systemd/user/cadre-goose-job-report.timer
  grep -q 'Persistent=true' ${files}/home-files/.config/systemd/user/cadre-goose-job-report.timer
  jobUnit=${files}/home-files/.config/systemd/user/cadre-goose-job-report.service
  grep -q 'Type=oneshot' $jobUnit
  grep -qx 'After=mesh-llm.service' $jobUnit
  jobStart=$(sed -n 's/^ExecStart=//p' $jobUnit)
  grep -q "/bin/goose run --recipe daily-report --params 'team=core' --params 'zone=100%'" "$jobStart"
  grep -q 'WorkingDirectory=/home/alice/src' $jobUnit
  # A recipe given as a Nix path runs from the store.
  grep -q -- '--recipe /nix/store/[^ ]*-home-manager.nix' "$(sed -n 's/^ExecStart=//p' ${files}/home-files/.config/systemd/user/cadre-goose-job-local.service)"
  if grep -q 'network.target' $serveUnit; then
    echo "Expected no network.target in a user unit" >&2
    exit 1
  fi
  test ! -e ${filesOllama}/home-files/.config/systemd/user/cadre-goose-serve.service

  # Goose custom provider provisioned declaratively (mesh.json left to runtime writer)
  test -f ${files}/home-files/.config/goose/custom_providers/cadre.json
  grep -q '"name":"cadre"' ${files}/home-files/.config/goose/custom_providers/cadre.json
  grep -q '"context_limit":65536' ${files}/home-files/.config/goose/custom_providers/cadre.json

  # Global hints for every goose session
  grep -qx 'Prefer small commits.' ${files}/home-files/.config/goose/.goosehints
  test ! -e ${filesOllama}/home-files/.config/goose/.goosehints

  # Tool permissions: declared tools move to their level, goose's own entries stay.
  permBin=$(grep -o '/nix/store/[^ ]*/bin/cadre-goose-permissions' ${files}/activate | head -n1)
  permDeclared=$(grep -o '/nix/store/[^ ]*cadre-goose-permissions.json' ${files}/activate | head -n1)
  perm=$TMPDIR/permission
  mkdir -p $perm
  emptyPerm=$(grep -o '/nix/store/[^ ]*cadre-goose-permissions.json' ${filesOllama}/activate | head -n1)
  "$permBin" $perm/none.yaml "$emptyPerm" $perm/none.json
  test ! -e $perm/none.yaml
  cat >$perm/permission.yaml <<'EOF'
  user:
    always_allow: [developer__shell, mine__tool]
    ask_before: []
    never_allow: []
  smart_approve:
    always_allow: [x__y]
    ask_before: []
    never_allow: []
  EOF
  "$permBin" $perm/permission.yaml "$permDeclared" $perm/state.json
  test "$(yq -o json -I0 '.user.always_allow' $perm/permission.yaml)" = '["mine__tool"]'
  test "$(yq -o json -I0 '.user.ask_before' $perm/permission.yaml)" = '["developer__shell"]'
  test "$(yq -o json -I0 '.user.never_allow' $perm/permission.yaml)" = '["github__delete_repository"]'
  test "$(yq -o json -I0 '.smart_approve.always_allow' $perm/permission.yaml)" = '["x__y"]'
  # Idempotent, and a dropped tool leaves the level cadre put it in.
  "$permBin" $perm/permission.yaml "$permDeclared" $perm/state.json
  test "$(yq -o json -I0 '.user.ask_before' $perm/permission.yaml)" = '["developer__shell"]'
  echo '{"developer__shell":"ask_before"}' >$perm/after.json
  "$permBin" $perm/permission.yaml $perm/after.json $perm/state.json
  test "$(yq -o json -I0 '.user.never_allow' $perm/permission.yaml)" = '[]'
  test "$(yq -o json -I0 '.user.ask_before' $perm/permission.yaml)" = '["developer__shell"]'
  test "$(yq -o json -I0 '.user.always_allow' $perm/permission.yaml)" = '["mine__tool"]'
  echo '{}' >$perm/nothing.json
  "$permBin" $perm/permission.yaml $perm/nothing.json $perm/state.json
  test "$(yq -o json -I0 '.user.ask_before' $perm/permission.yaml)" = '[]'
  test ! -e $perm/state.json
  # A damaged state file doesn't abort the activation either.
  echo 'not json' >$perm/broken.json
  "$permBin" $perm/odd.yaml "$permDeclared" $perm/broken.json
  echo '{"gone":"bogus","other":1}' >$perm/broken.json
  "$permBin" $perm/odd.yaml "$permDeclared" $perm/broken.json
  test "$(jq -c . $perm/broken.json)" = "$(jq -c . "$permDeclared")"
  # A `user` that isn't a map doesn't abort the activation.
  echo 'user: []' >$perm/odd.yaml
  "$permBin" $perm/odd.yaml "$permDeclared" $perm/odd.json
  test "$(yq -o json -I0 '.user.ask_before' $perm/odd.yaml)" = '["developer__shell"]'
  printf 'user:\n  always_allow: "foo"\n  ask_before: true\n' >$perm/odd.yaml
  "$permBin" $perm/odd.yaml "$permDeclared" $perm/odd.json
  test "$(yq -o json -I0 '.user.ask_before' $perm/odd.yaml)" = '["developer__shell"]'
  test "$(yq -o json -I0 '.user.always_allow' $perm/odd.yaml)" = '[]'
  # A new file has all three lists, which goose needs.
  "$permBin" $perm/fresh.yaml "$permDeclared" $perm/fresh.json
  test "$(yq -o json -I0 '.user.always_allow' $perm/fresh.yaml)" = '[]'
  test "$(stat -c %a $perm/fresh.yaml)" = 600

  # Goose teammates become goose subagents, as real files; other harnesses don't.
  agentsBin=$(grep -o '/nix/store/[^ ]*/bin/cadre-goose-agents' ${files}/activate | head -n1)
  agentsSrc=$(grep -o '/nix/store/[^ ]*-cadre-goose-agents ' ${files}/activate | head -n1)
  sub=$TMPDIR/subagents
  mkdir -p $sub/agents
  echo 'mine' >$sub/agents/writer.md
  "$agentsBin" $sub/agents $agentsSrc $sub/state
  test -f $sub/agents/planner.md
  test ! -L $sub/agents/planner.md
  test ! -e $sub/agents/reviewer.md
  test ! -e $sub/agents/coder.md
  test "$(sed -n 2p $sub/agents/planner.md)" = 'name: "planner"'
  grep -qx 'description: "Planner: Breaks work into steps."' $sub/agents/planner.md
  grep -qx 'model: "Qwen3-Planner"' $sub/agents/planner.md
  grep -qx 'You are Cadre Planner, Planner. Breaks work into steps.' $sub/agents/planner.md
  # A file of the user's own is kept and not claimed.
  test "$(cat $sub/agents/writer.md)" = mine
  test "$(cut -d' ' -f2 $sub/state)" = planner.md
  # An interrupted activation (file written, state not): identical content is claimed again.
  rm $sub/state
  "$agentsBin" $sub/agents $agentsSrc $sub/state
  test "$(cut -d' ' -f2 $sub/state)" = planner.md
  # A managed file the user changed is kept, and no longer cadre's.
  cp $sub/state $sub/state.before
  echo 'edited' >>$sub/agents/planner.md
  "$agentsBin" $sub/agents $agentsSrc $sub/state
  test "$(tail -n1 $sub/agents/planner.md)" = edited
  test ! -e $sub/state
  rm $sub/agents/planner.md
  cp $sub/state.before $sub/state
  "$agentsBin" $sub/agents $agentsSrc $sub/state
  # Teammates dropped later go again; the user's file stays.
  mkdir -p $sub/none
  "$agentsBin" $sub/agents $sub/none $sub/state
  test ! -e $sub/agents/planner.md
  test ! -e $sub/state
  test "$(cat $sub/agents/writer.md)" = mine
  rm $sub/agents/writer.md
  "$agentsBin" $sub/agents $agentsSrc $sub/state
  grep -qx 'Write short, plain docs.' $sub/agents/writer.md
  if grep -q '^model:' $sub/agents/writer.md; then
    echo "Expected no model line for a teammate without a model" >&2
    exit 1
  fi
  test ! -f ${files}/home-files/.config/goose/custom_providers/mesh.json

  # goose.settings and goose.extensions: merged into config.yaml at activation
  merge=$(grep -o '/nix/store/[^ ]*/bin/cadre-goose-merge' ${files}/activate | head -n1)
  declared=$(grep -o '/nix/store/[^ ]*cadre-goose-settings.json' ${files}/activate | head -n1)
  test -x "$merge"
  goose=$TMPDIR/goose

  # Nothing declared now or before: no config.yaml is created.
  emptyDeclared=$(grep -o '/nix/store/[^ ]*cadre-goose-settings.json' ${filesOllama}/activate | head -n1)
  "$merge" $goose/empty/config.yaml "$emptyDeclared" $goose/empty/state.json
  test ! -e $goose/empty/config.yaml

  # No config yet: the declared keys become the file.
  "$merge" $goose/new/config.yaml "$declared"
  test "$(yq '.active_provider' $goose/new/config.yaml)" = cadre
  test "$(yq '.extensions.buzz.type' $goose/new/config.yaml)" = stdio
  test "$(yq '.extensions.buzz.cmd' $goose/new/config.yaml)" = buzz-dev-mcp
  test "$(yq '.extensions.buzz.enabled' $goose/new/config.yaml)" = true
  test "$(yq '.extensions.buzz.envs.BUZZ_RELAY_URL' $goose/new/config.yaml)" = wss://buzz.example.com
  # tools.enable registers agent-task-queue, so goose calls go through the queue.
  test "$(yq '.extensions.agent-task-queue.cmd' $goose/new/config.yaml)" = "${testPkgs.agent-task-queue}/bin/agent-task-queue"
  test "$(yq '.extensions.agent-task-queue.envs.TASK_QUEUE_DATA_DIR' $goose/new/config.yaml)" = /home/alice/.local/state/agent-task-queue
  test "$(yq '.extensions.agent-task-queue.enabled' $goose/new/config.yaml)" = true
  # The backend's package reaches services.ollama: pkgs.ollama by default, else the declared one.
  test "${homeOllamaNoAutoStart.config.services.ollama.package.drvPath}" = "${testPkgs.ollama.drvPath}"
  test "${homeOllama.config.services.ollama.package.name}" = ollama-from-cadre
  # Block-style YAML: cadre doctor and the dashboard read it line by line.
  grep -q '^extensions:$' $goose/new/config.yaml

  # Goose's own keys and its extension toggle survive; declared keys win.
  mkdir -p $goose/old
  touch $goose/old/config.yaml
  chmod 644 $goose/old/config.yaml
  cat >$goose/old/config.yaml <<'EOF'
  active_provider: other
  GOOSE_MODE: smart
  extensions:
    buzz:
      enabled: false
      cmd: stale
      env_keys: [BUZZ_TOKEN]
    mine:
      enabled: true
      cmd: mine-mcp
  EOF
  "$merge" $goose/old/config.yaml "$declared"
  test "$(yq '.active_provider' $goose/old/config.yaml)" = cadre
  test "$(yq '.GOOSE_MODE' $goose/old/config.yaml)" = smart
  test "$(yq '.extensions.buzz.enabled' $goose/old/config.yaml)" = false
  test "$(yq '.extensions.buzz.cmd' $goose/old/config.yaml)" = buzz-dev-mcp
  test "$(yq '.extensions.mine.cmd' $goose/old/config.yaml)" = mine-mcp
  if grep -q '{' $goose/old/config.yaml; then
    echo "Expected block-style YAML after the merge" >&2
    exit 1
  fi
  test "$(yq '.extensions.buzz.env_keys[0]' $goose/old/config.yaml)" = BUZZ_TOKEN
  test "$(stat -c %a $goose/old/config.yaml)" = 600

  # Not a YAML map: set aside, not merged into.
  mkdir -p $goose/bad
  echo '- not a map' >$goose/bad/config.yaml
  "$merge" $goose/bad/config.yaml "$declared"
  grep -q 'not a map' $goose/bad/config.yaml.invalid
  test "$(yq '.active_provider' $goose/bad/config.yaml)" = cadre

  # A symlinked config is replaced by a real file; its target stays as it was.
  mkdir -p $goose/link
  echo 'GOOSE_MODE: smart' >$goose/link/target.yaml
  ln -s target.yaml $goose/link/config.yaml
  "$merge" $goose/link/config.yaml "$declared"
  test ! -L $goose/link/config.yaml
  test "$(yq '.GOOSE_MODE' $goose/link/config.yaml)" = smart
  test "$(yq '.active_provider' $goose/link/config.yaml)" = cadre
  test "$(cat $goose/link/target.yaml)" = 'GOOSE_MODE: smart'

  # Keys no longer declared are removed: a dropped extension whole, other keys
  # only while they still hold the declared value.
  mkdir -p $goose/retire
  cat >$goose/retire/before.json <<'EOF'
  {"GOOSE_MODE":"smart","list":["a"],"providers":{"cadre":{"model":"A"}},"extensions":{"keep":{"cmd":"k","enabled":true,"envs":{"X":"1","Y":"2"}},"drop":{"cmd":"d","enabled":true}}}
  EOF
  cat >$goose/retire/after.json <<'EOF'
  {"extensions":{"keep":{"cmd":"k","enabled":true,"envs":{"X":"1"}}}}
  EOF
  printf 'mine: 1\n' >$goose/retire/config.yaml
  "$merge" $goose/retire/config.yaml $goose/retire/before.json $goose/retire/state.json
  yq -i '.GOOSE_MODE = "auto" | .extensions.drop.enabled = false' $goose/retire/config.yaml
  "$merge" $goose/retire/config.yaml $goose/retire/after.json $goose/retire/state.json
  test "$(yq '.mine' $goose/retire/config.yaml)" = 1
  test "$(yq '.GOOSE_MODE' $goose/retire/config.yaml)" = auto
  test "$(yq '.list' $goose/retire/config.yaml)" = null
  test "$(yq '.providers' $goose/retire/config.yaml)" = null
  test "$(yq '.extensions.drop' $goose/retire/config.yaml)" = null
  test "$(yq '.extensions.keep.envs.Y' $goose/retire/config.yaml)" = null
  test "$(yq '.extensions.keep.envs.X' $goose/retire/config.yaml)" = 1

  # Declared nulls stay, empty maps go, a map that became a list doesn't break the
  # activation, and with nothing declared any more the state goes too.
  mkdir -p $goose/edge
  echo '{"nul":null,"providers":{"empty":{}},"shape":{"a":1,"n":null}}' >$goose/edge/before.json
  echo '{"nul":null,"shape":[1]}' >$goose/edge/after.json
  "$merge" $goose/edge/config.yaml $goose/edge/before.json $goose/edge/state.json
  "$merge" $goose/edge/config.yaml $goose/edge/after.json $goose/edge/state.json
  "$merge" $goose/edge/config.yaml $goose/edge/after.json $goose/edge/state.json
  test "$(yq 'has("nul")' $goose/edge/config.yaml)" = true
  test "$(yq '.providers' $goose/edge/config.yaml)" = null
  test "$(yq -o json -I0 '.shape' $goose/edge/config.yaml)" = '[1]'
  test "$(jq -c . $goose/edge/state.json)" = '{"nul":null,"shape":[1]}'
  echo '{}' >$goose/edge/none.json
  "$merge" $goose/edge/config.yaml $goose/edge/none.json $goose/edge/state.json
  test ! -e $goose/edge/state.json
  test "$(yq 'has("shape")' $goose/edge/config.yaml)" = false
  ln -sf config.yaml $goose/edge/link.yaml
  "$merge" $goose/edge/link.yaml $goose/edge/none.json $goose/edge/state.json
  test -L $goose/edge/link.yaml

  # programs.mcp.servers as goose extensions
  mcp=$(grep -o '/nix/store/[^ ]*cadre-goose-settings.json' ${filesMcp}/activate | head -n1)
  test "$(yq -oy '.extensions.local.type' $mcp)" = stdio
  test "$(yq -oy '.extensions.local.cmd' $mcp)" = local-mcp
  test "$(yq -oy '.extensions.local.args[0]' $mcp)" = --stdio
  test "$(yq -oy '.extensions.local.envs.PLAIN' $mcp)" = 1
  test "$(yq -oy '.extensions.local.enabled' $mcp)" = true
  test "$(yq -oy '.extensions.remote.type' $mcp)" = streamable_http
  test "$(yq -oy '.extensions.remote.uri' $mcp)" = https://mcp.example.com/mcp
  test "$(yq -oy '.extensions.remote.headers.X-Team' $mcp)" = cadre
  # {env:NAME} becomes goose's ''${NAME}, resolved from the environment at start.
  test "$(yq -oy '.extensions.remote.headers.Authorization' $mcp)" = 'Bearer ''${MCP_TOKEN}'
  test "$(yq -oy '.extensions.remote.env_keys[0]' $mcp)" = MCP_TOKEN
  test "$(yq -oy '.extensions.local.env_keys' $mcp)" = null
  test "$(yq -oy '.extensions.off.enabled' $mcp)" = false
  test "$(yq -oy '.extensions.both.cmd' $mcp)" = from-cadre
  # The secret stays out of the config: a wrapper reads the file at start.
  test "$(yq -oy '.extensions.secret.envs.TOKEN' $mcp)" = null
  wrapper=$(yq -oy '.extensions.secret.cmd' $mcp)
  grep -q '/run/secrets/token' "$wrapper"
  grep -q 'secret-mcp' "$wrapper"

  # node.enable = false: no backend service, the CLI and the Goose provider stay
  test ! -e ${filesClient}/home-files/.config/systemd/user/mesh-llm.service
  test -x ${filesClient}/home-path/bin/cadre
  test -f ${filesClient}/home-files/.config/goose/custom_providers/cadre.json
  test ! -e ${filesClientOllama}/home-files/.config/systemd/user/ollama.service
  test -f ${filesClientOllama}/home-files/.config/goose/custom_providers/cadre.json

  # Ollama backend: enables ollama service via alias, no mesh-llm unit or mesh-llm wrapper dep
  ollamaUnit=${filesOllama}/home-files/.config/systemd/user/ollama.service
  test -f $ollamaUnit
  grep -q 'WantedBy=default.target' $ollamaUnit
  test ! -f ${filesOllama}/home-files/.config/systemd/user/mesh-llm.service
  test -x ${filesOllama}/home-path/bin/cadre
  test "$(${filesOllama}/home-path/bin/cadre --version)" = "cadre 0.1.0"
  if grep -q 'mesh-llm' ${filesOllama}/home-path/bin/cadre; then
    echo "Expected Ollama-only HM cadre wrapper not to pull mesh-llm" >&2
    exit 1
  fi
  test -f ${filesOllama}/home-files/.config/goose/custom_providers/cadre.json
  grep -q '"name":"cadre"' ${filesOllama}/home-files/.config/goose/custom_providers/cadre.json
  grep -q '"context_limit":32768' ${filesOllama}/home-files/.config/goose/custom_providers/cadre.json
  test ! -f ${filesOllama}/home-files/.config/goose/custom_providers/mesh.json

  # Ollama backend with autoStart = false: unit exists without WantedBy
  ollamaNoAutoUnit=${filesOllamaNoAutoStart}/home-files/.config/systemd/user/ollama.service
  test -f $ollamaNoAutoUnit
  if grep -q 'WantedBy=' $ollamaNoAutoUnit; then
    echo "Expected no WantedBy in ollama service when autoStart is false" >&2
    exit 1
  fi

  # On a host running services.cadre: its node, backend and models; nothing it installs twice.
  test "${lib.boolToString onHost.node.enable}" = false
  test "${onHost.backend}" = ollama
  test "${onHost.package.pname}" = hello
  test "${onHost.goose.model}" = HostModel
  test ! -e ${filesOnHost}/home-files/.config/systemd/user/ollama.service
  test ! -e ${filesOnHost}/home-path/bin/goose
  test ! -e ${filesOnHost}/home-path/bin/review
  test ! -e ${filesOnHost}/home-path/bin/cadre
  test -x ${filesOnHost}/home-path/bin/berd
  test -f ${filesOnHost}/home-files/.config/goose/custom_providers/cadre.json
  hostDeclared=$(grep -o '/nix/store/[^ ]*cadre-goose-settings.json' ${filesOnHost}/activate | head -n1)
  test "$(yq -oy '.providers.cadre.model' "$hostDeclared")" = HostModel

  # goose.model defaults to the first of models
  test "$(yq -oy '.providers.cadre.model' "$declared")" = Qwen3-8B-Q4_K_M

  touch $out
''
