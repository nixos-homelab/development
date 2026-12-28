{
  description = "NixOS Homelab Development";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    import-tree.url = "github:denful/import-tree";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.docs.follows = "docs";
    };
    homelab-shared = {
      url = "github:nixos-homelab/shared";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-monitoring.follows = "homelab-monitoring";
      inputs.import-tree.follows = "import-tree";
      inputs.docs.follows = "docs";
    };
    homelab-storage = {
      url = "github:nixos-homelab/storage";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.homelab-shared.follows = "homelab-shared";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-monitoring.follows = "homelab-monitoring";
      inputs.docs.follows = "docs";
      inputs.import-tree.follows = "import-tree";
    };
    # What shared's k3s module takes its log options from
    homelab-monitoring = {
      url = "github:nixos-homelab/monitoring";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-shared.follows = "homelab-shared";
      inputs.homelab-storage.follows = "homelab-storage";
      inputs.docs.follows = "docs";
      inputs.import-tree.follows = "import-tree";
      inputs.homelab-development.follows = "";
    };
    # Paseo for the paseo and paseo-web modules: the daemon, the CLI and the browser build of the web app
    paseo = {
      url = "github:getpaseo/paseo/v0.22.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    docs = {
      url = "github:andsens/nix-docs";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };
  outputs =
    {
      systems,
      flake-parts,
      nixpkgs,
      ...
    }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } (
      {
        config,
        self,
        inputs,
        lib,
        ...
      }:
      let
        features = lib.attrValues config.homelab.features;
      in
      {
        imports = [
          ./nix/features.nix
          (inputs.import-tree ./nix/modules)
        ];
        systems = import systems;
        perSystem =
          { pkgs, lib, ... }:
          let
            hosts = {
              forgejo = ./nix/hosts/forgejo.nix;
              paseo = ./nix/hosts/paseo.nix;
            };
            # The `inputs` of the host files
            hostInputs = inputs // {
              homelab-development = self;
            };
            # Every module of this flake on, with the host files that go with them
            workloads =
              features
              ++ lib.attrValues hosts
              ++ [
                {
                  homelab = {
                    paseo = {
                      # Every part of the module
                      repositories = [
                        {
                          repo = "nixos-homelab/development";
                          path = "homelab/development";
                        }
                      ];
                      git = {
                        tokens.nixos-homelab = [
                          "ro"
                          "rw"
                        ];
                        # A stand-in
                        credentialHelper = lib.getExe pkgs.hello;
                        user = {
                          name = "Paseo";
                          email = "paseo@example.org";
                        };
                      };
                      nix.enable = true;
                      kubernetes.clusterRoles = [ "view" ];
                      agents = {
                        claude-code = {
                          enable = true;
                          managedSettings.permissions.allow = [ "Bash(hello)" ];
                        };
                        codex = {
                          enable = true;
                          settings.analytics.enabled = false;
                        };
                      };
                      instructions = "Hello";
                      mcpServers.hello.command = lib.getExe pkgs.hello;
                      homeFiles.".config/hello" = pkgs.writeText "hello" "Hello";
                      beads = {
                        # Stand-ins: br is unfree
                        package = pkgs.hello;
                        syncPackage = pkgs.hello;
                        repository = "homelab/development";
                      };
                    };
                    # A stand-in for the server of a workload, here the forgejo one
                    mcp.servers.forgejo = {
                      running = true;
                      package = pkgs.hello;
                      service.port = 3000;
                      secrets = {
                        HELLO_TOKEN.description = "Token of hello";
                        FORGEJO_PASSWORD = {
                          description = "Password of the Forgejo admin";
                          source = "FORGEJO_ADMIN_PASSWORD";
                        };
                      };
                    };
                  };
                }
              ];
            # What the fixture of shared sets options of
            fixtureModules = [ inputs.homelab-shared.nixosModules.k3s ];
            # The same with Alloy and homepage
            testModules = workloads ++ [
              inputs.homelab-monitoring.nixosModules.alloy
              inputs.homelab-shared.nixosModules.homepage
            ];
            # A whole configuration with Grafana and Loki on, to have the alert rules and dashboards
            withGrafana =
              (inputs.nixpkgs.lib.nixosSystem {
                specialArgs.inputs = hostInputs;
                modules = [
                  inputs.homelab-monitoring.nixosModules.grafana
                  inputs.homelab-monitoring.nixosModules.loki
                ]
                ++ fixtureModules
                ++ testModules
                ++ [
                  inputs.homelab-shared.lib.checks.fixture
                  { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                ];
              }).config;
          in
          {
            # One lock node per homelab repo
            checks.flake-lock = inputs.homelab-shared.lib.checks.flakeLock {
              inherit pkgs;
              lockFile = ./flake.lock;
            };
            # The follows that flake-edit derives from the lock
            checks.flake-follows = inputs.homelab-shared.lib.checks.flakeFollows {
              inherit pkgs;
              flake = ./flake.nix;
              lockFile = ./flake.lock;
            };
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            # Nix files as nixfmt writes them
            checks.formatting = pkgs.runCommand "formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
              find ${self} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';
            # Each workload feature evaluates with k3s, the host module of shared and its own host file, and nothing else
            checks.alone = inputs.homelab-shared.lib.checks.alone {
              inherit pkgs;
              inputs = hostInputs;
              features = lib.getAttrs [ "forgejo" "paseo" "paseo-relay" "paseo-web" ] self.nixosModules;
              inherit hosts;
              readme = ./README.md;
            };
            checks.manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              inputs = hostInputs;
              modules = testModules;
            };
            # The workloads of this flake with the contracts of homepage, Alloy, Grafana, Loki and Mimir and none of their
            # implementations; the PostgreSQL and Redis implementations only where a workload asserts on their presence
            checks.without-providers = inputs.homelab-monitoring.lib.providers.check {
              inherit pkgs;
              inputs = hostInputs;
              modules = workloads;
            };
            # The parsers of the workloads of this flake on their examples, through the pinned Alloy and Loki
            checks.logs = inputs.homelab-monitoring.lib.logs.check {
              inherit pkgs;
              inputs = hostInputs;
              modules = testModules;
            };
            # The PromQL of the alert rules of this flake through promtool
            checks.promql = inputs.homelab-monitoring.lib.alerts.check {
              inherit pkgs;
              inputs = hostInputs;
              modules = testModules;
            };
            # The dashboards of this flake against the JSON schemas of the Grafana Foundation SDK
            checks.dashboards = inputs.homelab-monitoring.lib.grafana.check {
              inherit pkgs;
              inputs = hostInputs;
              modules = testModules;
            };
            # The LogQL of the alert rules and dashboards through the pinned Loki
            checks.logql = inputs.homelab-monitoring.lib.logs.queries {
              inherit pkgs;
              config = withGrafana;
              # What the k3s panels of the Cluster dashboard query
              streams = [
                {
                  source = "journal";
                  node = "nas";
                  unit = "k3s.service";
                  program = "k3s";
                  service_name = "k3s";
                }
              ];
            };
            # The files the agent CLIs read, as the test configuration renders them
            checks.paseo-agents =
              let
                files =
                  name:
                  lib.findFirst (
                    p: p.name or "" == "paseo-${name}-files"
                  ) (throw "No files of ${name} in the image") withGrafana.homelab.paseo.imageContents;
              in
              pkgs.runCommand "paseo-agents"
                {
                  nativeBuildInputs = [
                    pkgs.jq
                    pkgs.remarshal
                  ];
                }
                ''
                  claude=${files "claude-code"}/etc/claude-code
                  jq -e '.permissions.allow == ["Bash(hello)"]' $claude/managed-settings.json
                  [[ $(<$claude/CLAUDE.md) == Hello ]]
                  toml2json ${files "codex"}/etc/codex/config.toml | jq -e '
                    .developer_instructions == "Hello"
                    and .mcp_servers.hello == { command: "${lib.getExe pkgs.hello}" }
                    and .analytics.enabled == false'
                  touch $out
                '';
            packages = {
              options-docs = inputs.docs.lib.docs.options {
                inherit pkgs;
                modules = features;
                repoPath = toString self;
                repoLinkPrefix = "https://github.com/nixos-homelab/development/blob/main";
                prefixGroups = {
                  forgejo = [ "homelab.forgejo" ];
                  homepage = [ "homelab.homepage.sections" ];
                  mcp = [ "homelab.mcp" ];
                  paseo-relay = [ "homelab.paseo-relay" ];
                  paseo = [ "homelab.paseo" ];
                  paseo-web = [ "homelab.paseo-web" ];
                };
              };
              manual-docs = inputs.docs.lib.mkdocs.manual {
                inherit pkgs;
                rootDoc = ./README.md;
              };
            };
          };
      }
    );
}
