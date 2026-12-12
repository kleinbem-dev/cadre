# The home-manager module in a user's configuration: the user service,
# declarative teammates, and builder tools build cleanly.
{
  pkgs,
  home-manager,
  module,
}:

let
  # Stub external C++/Rust/Go binaries (evaluated in `packages.*`) so headless HM checks stay fast on CI runners;
  # leave `pi-acp` and `amp-acp` unstubbed so `packages` and `legacyPackages` wiring is exercised end-to-end.
  testPkgs = pkgs.extend (
    final: _prev: {
      mesh-llm = (final.writeShellScriptBin "mesh-llm" "exit 0").overrideAttrs {
        meta = {
          mainProgram = "mesh-llm";
          platforms = final.lib.platforms.unix;
        };
      };
      berd = final.writeShellScriptBin "berd" "exit 0";
      buzz-app = final.writeShellScriptBin "buzz-app" "exit 0";
      buzz-cli = final.writeShellScriptBin "buzz" "exit 0";
      block-review = final.writeShellScriptBin "review" "exit 0";
      ai-rules = final.writeShellScriptBin "ai-rules" "exit 0";
      braindump = final.writeShellScriptBin "braindump" "exit 0";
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

  moduleWithoutLegacy = import ../modules/home-manager/cadre.nix {
    packages.${pkgs.stdenv.hostPlatform.system} = {
      cadre = pkgs.callPackage ../package.nix { mesh-llm = null; };
      inherit (pkgs) goose-cli;
      mesh-llm = pkgs.hello;
    };
    legacyPackages = { };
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
in
pkgs.runCommand "cadre-home-manager" { } ''
  unit=${files}/home-files/.config/systemd/user/mesh-llm.service
  grep -q 'WantedBy=default.target' $unit
  node=$(sed -n 's/^ExecStart=//p' $unit)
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
  test -x ${files}/home-path/bin/review
  test -x ${files}/home-path/bin/braindump
  test -x ${files}/home-path/bin/berd
  test -f ${files}/home-path/share/applications/cadre-berd.desktop
  test -f ${files}/home-path/share/applications/cadre-buzz.desktop
  grep -q "GOOSE_TELEMETRY_OFF=\"1\"" ${files}/home-path/etc/profile.d/hm-session-vars.sh

  # Declarative teammates written to ~/.config/cadre/agents.json
  test -f ${files}/home-files/.config/cadre/agents.json
  grep -q '@reviewer' ${files}/home-files/.config/cadre/agents.json
  grep -q 'pi-acp' ${files}/home-files/.config/cadre/agents.json
  grep -q 'amp-acp' ${files}/home-files/.config/cadre/agents.json
  grep -Eq '"model": *"Qwen3-Reviewer"' ${files}/home-files/.config/cadre/agents.json
  grep -Eq '"model": *""' ${files}/home-files/.config/cadre/agents.json

  test "${if !(builtins.tryEval hmMissingHarness).success then "1" else "0"}" = "1"

  # Goose custom provider provisioned declaratively (mesh.json left to runtime writer)
  test -f ${files}/home-files/.config/goose/custom_providers/cadre.json
  grep -q '"name":"cadre"' ${files}/home-files/.config/goose/custom_providers/cadre.json
  test ! -f ${files}/home-files/.config/goose/custom_providers/mesh.json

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

  touch $out
''
