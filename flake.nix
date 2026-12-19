{
  description = "NixOS Homelab Development";
  inputs = {
    systems.url = "github:nix-systems/default-linux";
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";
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
      inputs.import-tree.follows = "import-tree";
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
            # Every module of this flake on, with the PostgreSQL that Forgejo asserts on
            workloads = features ++ [
              inputs.homelab-storage.nixosModules.postgresql
              {
                nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";
                homelab = {
                  postgresql.enable = true;
                  forgejo.enable = true;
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
            # What the fixture of shared sets options of
            fixtureModules = [
              inputs.homelab-shared.nixosModules.k3s
              # Dead once the flip of shared has landed: the fixture then sets no options of cert-manager
              inputs.homelab-shared.nixosModules.cert-manager
              { homelab.cert-manager.enable = false; }
            ];
            # The same with Alloy and homepage on
            testModules = workloads ++ [
              inputs.homelab-monitoring.nixosModules.alloy
              inputs.homelab-shared.nixosModules.homepage
              {
                homelab = {
                  # Evaluates the metrics parts of the modules, off with Alloy
                  alloy.enable = true;
                  # Dead once the flip of shared has landed: homepage is on where it is imported
                  homepage.enable = true;
                };
              }
            ];
            # A whole configuration with Grafana and Loki on, to have the alert rules and dashboards
            withGrafana =
              (inputs.nixpkgs.lib.nixosSystem {
                modules =
                  [
                    inputs.homelab-monitoring.nixosModules.grafana
                    inputs.homelab-monitoring.nixosModules.loki
                  ]
                  ++ fixtureModules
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
            # The workloads of this flake with the contracts of homepage, Alloy, Grafana, Loki and Mimir and none of their
            # implementations; the PostgreSQL and Redis implementations only where a workload asserts on their presence.
            # The manifests as `manifests` checks them, none of the five present, nothing deployed for Alloy to scrape
            checks.without-providers =
              let
                providers = [
                  "alloy"
                  "grafana"
                  "homepage"
                  "loki"
                  "mimir"
                ];
                inherit
                  (inputs.nixpkgs.lib.nixosSystem {
                    modules =
                      fixtureModules
                      ++ workloads
                      ++ map (p: inputs.homelab-monitoring.nixosModules."${p}-contract") [
                        "alloy"
                        "grafana"
                        "loki"
                        "mimir"
                      ]
                      ++ [
                        inputs.homelab-shared.nixosModules.homepage-contract
                        inputs.homelab-shared.lib.checks.fixture
                        { nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system; }
                      ];
                  })
                  config
                  ;
                present = lib.filter (p: config.homelab.${p}.present) providers;
              in
              assert lib.assertMsg (present == [ ]) "Present without an implementation: ${toString present}";
              pkgs.runCommand "without-providers"
                {
                  nativeBuildInputs = [ pkgs.yq-go ];
                  manifests = inputs.homelab-shared.lib.checks.manifests {
                    inherit pkgs config;
                    name = "without-providers";
                  };
                }
                ''
                  # The cert-manager release serves its metrics whether or not anything scrapes them
                  scraped=$(yq e -N '(.items[]? // .)
                    | select(.kind == "ServiceMonitor" or .kind == "PodMonitor"
                      or (.kind == "Service" and ([.spec.ports[]? | select(.name // "" | test("metrics"))] | length > 0))
                      or ([.. | select(tag == "!!map") | select(has("image") and (.name | tag == "!!str"))
                        | select(.name | test("exporter"))] | length > 0))
                    | (.metadata.namespace // "") + "/" + .kind + "/" + .metadata.name' ${config.homelab.cluster.payload}/*.yaml \
                    | grep -v '^cert-manager/' || true)
                  if [[ -n $scraped ]]; then
                    printf "Deployed for Alloy to scrape:\n%s\n" "$scraped" >&2
                    exit 1
                  fi
                  touch $out
                '';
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
