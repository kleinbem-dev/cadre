# Both modules on one booted machine: the system node, and a home-manager user who
# opts in. Checks what only a running system shows: the activation writes a
# config.yaml real goose reads, the user follows the system node instead of
# starting a second one, and `cadre doctor` finds it.
{
  pkgs,
  module,
  homeModule,
  home-manager,
}:

let
  # A stand-in node: the OpenAI-style model list on mesh-llm's API port.
  fakeMesh = pkgs.writeShellApplication {
    name = "mesh-llm";
    meta.platforms = pkgs.lib.platforms.linux;
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 -c '
      import http.server, json
      class H(http.server.BaseHTTPRequestHandler):
          def do_GET(self):
              body = json.dumps({"data": [{"id": "HostModel"}]}).encode()
              self.send_response(200)
              self.send_header("Content-Type", "application/json")
              self.end_headers()
              self.wfile.write(body)
      http.server.HTTPServer(("127.0.0.1", 9337), H).serve_forever()
      '
    '';
  };
in
pkgs.testers.runNixOSTest {
  name = "cadre-vm";
  # The NixOS module adds cadre's overlay to nixpkgs.overlays itself.
  node.pkgsReadOnly = false;

  nodes.machine = {
    imports = [
      module
      home-manager.nixosModules.home-manager
    ];

    services.cadre = {
      enable = true;
      package = fakeMesh;
      models = [ "HostModel" ];
    };

    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
    };

    home-manager = {
      useGlobalPkgs = true;
      users.alice = {
        imports = [ homeModule ];
        home.stateVersion = "26.05";
        services.cadre = {
          enable = true;
          goose = {
            settings.GOOSE_MODE = "smart_approve";
            extensions.vmcheck.cmd = "true";
          };
        };
      };
    };
  };

  testScript = ''
    machine.wait_for_unit("mesh-llm.service")
    machine.wait_for_open_port(9337)
    machine.wait_for_unit("home-manager-alice.service")

    def alice(cmd):
        return machine.succeed(f"su - alice -c '{cmd}'")

    with subtest("the user follows the system node"):
        machine.fail("test -e /home/alice/.config/systemd/user/mesh-llm.service")
        machine.fail("test -e /etc/profiles/per-user/alice/bin/goose")
        machine.fail("test -e /etc/profiles/per-user/alice/bin/cadre")

    with subtest("goose reads the declared settings"):
        machine.succeed("test $(stat -c %a /home/alice/.config/goose/config.yaml) = 600")
        info = alice("goose info -v")
        print(info)
        for want in ["smart_approve", "vmcheck", "HostModel"]:
            assert want in info, f"{want} missing from goose info -v"

    with subtest("cadre doctor finds the node and the extension"):
        doctor = alice("cadre doctor")
        print(doctor)
        assert "[ready]" in doctor and "HostModel" in doctor, "node not ready in cadre doctor"
        assert "vmcheck" in doctor, "extension missing from cadre doctor"
  '';
}
