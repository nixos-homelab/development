{
  description = "NixOS Homelab Development";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts.url = "github:hercules-ci/flake-parts";
    kube-generators.url = "github:farcaller/nix-kube-generators";
    setup-secrets = {
      url = "github:andsens/nixos-setup-secrets";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    homelab-shared = {
      url = "github:nixos-homelab/shared";
      inputs.systems.follows = "systems";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.setup-secrets.follows = "setup-secrets";
      inputs.kube-generators.follows = "kube-generators";
      inputs.homelab-monitoring.follows = "homelab-monitoring";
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
      inputs.homelab-development.follows = "";
    };
    # The daemon and CLI of the paseo module, at the version of the desktop app it pairs with
    paseo = {
      url = "github:getpaseo/paseo/v0.19.2";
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
        flake-parts-lib,
        self,
        inputs,
        lib,
        ...
      }:
      let
        inherit (flake-parts-lib) importApply;
      in
      {
        systems = import systems;
        flake = {
          lib = {
            importsApply = map (path: importApply path { inherit self inputs; });
          };
          nixosModules = {
            forgejo = importApply ./nix/modules/forgejo { inherit self inputs; };
            homepage = importApply ./nix/modules/homepage { inherit self inputs; };
            paseo-relay = importApply ./nix/modules/paseo-relay { inherit self inputs; };
            mcp = importApply ./nix/modules/mcp { inherit self inputs; };
            paseo = importApply ./nix/modules/paseo { inherit self inputs; };
            paseo-web = importApply ./nix/modules/paseo-web { inherit self inputs; };
          };
        };
        perSystem =
          { pkgs, lib, ... }:
          let
            # Every module of this flake on
            testModules = lib.attrValues self.nixosModules ++ [
              {
                nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";
                homelab = {
                  # Evaluates the metrics parts of the modules, off with Alloy
                  alloy.enable = true;
                  postgresql.enable = true;
                  forgejo.enable = true;
                  homepage.enable = true;
                  paseo-relay.enable = true;
                  paseo = {
                    enable = true;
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
                    mcpServers.hello.command = lib.getExe pkgs.hello;
                    claudeSettings.permissions.allow = [ "Bash(hello)" ];
                    homeFiles.".claude/CLAUDE.md" = pkgs.writeText "CLAUDE.md" "Hello";
                    beads = {
                      # Stand-ins: br is unfree
                      package = pkgs.hello;
                      syncPackage = pkgs.hello;
                      repository = "homelab/development";
                    };
                  };
                  paseo-web.enable = true;
                  # A stand-in for the server of a workload, here the forgejo one
                  mcp.servers.forgejo = {
                    running = true;
                    package = pkgs.hello;
                    service.port = 3000;
                    secrets.HELLO_TOKEN.description = "Token of hello";
                  };
                };
              }
            ];
            # A whole configuration with Grafana and Loki on, to have the alert rules and dashboards
            withGrafana =
              (inputs.nixpkgs.lib.nixosSystem {
                modules =
                  lib.attrValues inputs.homelab-shared.nixosModules
                  ++ lib.attrValues inputs.homelab-monitoring.nixosModules
                  ++ testModules
                  ++ [
                    inputs.homelab-shared.lib.checks.fixture
                    { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                    {
                      homelab = {
                        grafana.enable = true;
                        loki.enable = true;
                      };
                    }
                  ];
              }).config;
          in
          {
            # One lock node per homelab repo
            checks.flake-lock = inputs.homelab-shared.lib.checks.flakeLock {
              inherit pkgs;
              lockFile = ./flake.lock;
            };
            # Dead Nix code. Pattern names stay: modules take { config, lib, pkgs, ... } whether they use them or not
            checks.deadnix = pkgs.runCommand "deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              deadnix --fail --no-lambda-pattern-names ${self}
              touch $out
            '';
            checks.manifests = inputs.homelab-shared.lib.checks.manifests {
              inherit pkgs;
              modules = testModules;
            };
            # The parsers of the workloads of this flake on their examples, through the pinned Alloy and Loki
            checks.logs = inputs.homelab-monitoring.lib.logs.check {
              inherit pkgs;
              modules = testModules;
            };
            # The PromQL of the alert rules of this flake through promtool
            checks.promql = inputs.homelab-monitoring.lib.alerts.check {
              inherit pkgs;
              config = withGrafana;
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
            packages = {
              options-docs = inputs.docs.lib.docs.options {
                inherit pkgs;
                modules = lib.attrValues self.nixosModules;
                repoPath = toString self;
                repoLinkPrefix = "https://github.com/nixos-homelab/development/blob/main";
                prefixGroups = {
                  forgejo = [
                    "homelab.forgejo"
                    "homelab.homepage.integrations.forgejo"
                  ];
                  homepage = [ "homelab.homepage.sections" ];
                  paseo-relay = [ "homelab.paseo-relay" ];
                  paseo = [ "homelab.paseo" ];
                  paseo-web = [
                    "homelab.paseo-web"
                    "homelab.homepage.integrations.paseo-web"
                  ];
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
