# The stack's packages on top of nixpkgs, for the NixOS module and anyone who
# wants them in their own pkgs. Prefers nix-packages (including pinned nixpkgs
# PRs) over nixpkgs so ahead-of-tree fixes are dogfooded until merged upstream.
inputs: final: prev:
let
  upstream = inputs.nix-packages.overlays.default final prev;
  pick = name: upstream.${name} or prev.${name};
in
{
  mesh-llm = pick "mesh-llm";
  mesh-llm-cuda = pick "mesh-llm-cuda";
  mesh-llm-rocm = pick "mesh-llm-rocm";
  mesh-llm-vulkan = pick "mesh-llm-vulkan";
  buzz-app = pick "buzz-app";
  buzz-cli = pick "buzz-cli";
  buzz-relay = pick "buzz-relay";
  buzz-acp = pick "buzz-acp";
  buzz-agent = pick "buzz-agent";
  buzz-dev-mcp = pick "buzz-dev-mcp";
  pi-acp = pick "pi-acp";
  amp-acp = pick "amp-acp";
  codex-acp = pick "codex-acp";
  claude-agent-acp = pick "claude-agent-acp";
  berd = pick "berd";
  block-review = pick "block-review";
  ai-rules = pick "ai-rules";
  braindump = pick "braindump";
  git-credential-nostr = pick "git-credential-nostr";
  git-sign-nostr = pick "git-sign-nostr";
  codecrucible = pick "codecrucible";
  agent-task-queue = pick "agent-task-queue";
  aittributor = pick "aittributor";
  cadre-ai = final.callPackage ./package.nix { };
  cadre = final.cadre-ai;
  cadre-web = final.cadre-ai.web;
}
