# nixos-homelab-development

Software development on top of [nixos-homelab](https://github.com/nixos-homelab/shared):
a private Forgejo with its Actions runner in the cluster, and Renovate
keeping the dependencies of its repositories up to date.

For the full list of module options, see [the documentation](https://nixos-homelab.github.io/development/), under Options.

## Setup

```nix
{
  inputs = {
    ...
    homelab-development = {
      url = "github:nixos-homelab/development";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    homelab-storage = {
      url = "github:nixos-homelab/storage";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ...
  };
}
```

A host sets what [the setup of homelab-shared](https://github.com/nixos-homelab/shared#setup)
names.

A host that runs forgejo adds the PostgreSQL of `homelab-storage`, which
**forgejo** asserts is present:

```nix
{ inputs, ... }:
{
  imports = [
    inputs.homelab-development.nixosModules.forgejo
    inputs.homelab-storage.nixosModules.postgresql
  ];
}
```

A host that runs paseo adds the relay and the Gateway in front of it, and
permits the unfree package of `agents.claude-code`:

```nix
{ inputs, ... }:
{
  imports = [
    inputs.homelab-development.nixosModules.paseo
    inputs.homelab-development.nixosModules.paseo-relay
    inputs.homelab-development.nixosModules.paseo-web
  ];
  nixpkgs.config.allowUnfreePackages = [ "claude-code" ];
}
```

- `paseo-relay` and `paseo-web`: the address **paseo** puts in its
  pairing links. Without them, set `homelab.paseo.relay.publicEndpoint`.
- `nixpkgs.config.allowUnfreePackages`: `claude-code`, the CLI of
  `homelab.paseo.agents.claude-code`, is unfree.

Importing a module turns its workload on; `homelab.<name>.enable = false` turns it off.

## Modules

- **forgejo**: Forgejo with its database in the `postgresql` module of
  `homelab-storage`, local accounts only and registration closed. The web UI
  and SSH share the address of its Gateway: HTTPS on 443, git over SSH on
  port 22 to Forgejo's built-in SSH server. An admin user is created at
  start, `forgejo-admin` with the address `forgejo-admin@<domain>`, and a
  password `setup-secrets` generates into the Secret `forgejo-secrets`
  (`ADMIN_PASSWORD`). The data is on a volume of 10Gi. Name, address and
  size are set on the instance:

  ```nix
  homelab.kubernetes.submodules.instances.forgejo = {
    args.container.env = {
      ADMIN_USERNAME.value = "admin";
      ADMIN_EMAIL.value = "admin@example.org";
    };
    config.kubernetes.resources.persistentVolumeClaims.forgejo.spec.resources.requests.storage = "50Gi";
  };
  ```
- **mcp**: `homelab.mcp.servers`, the MCP servers of the workloads. Each
  workload module declares its own, whether the workload runs in the
  configuration or not, and each agent host runs those of the workloads
  it reaches: the `paseo` module here, an agent sandbox elsewhere. A
  server is a stdio package that reaches its workload at
  `HOMELAB_MCP_URL`, signs in as `HOMELAB_MCP_USER` where the workload
  trusts a user name, and reads its `secrets` from environment variables
  of those names. Each host has credentials of its own, except for a
  secret with a `source`, the setup-secrets source that already holds the
  credential where the workload runs: hosts there take it from that. `enable`
  (default true) is the switch a configuration sets to keep a server
  from its agent hosts, and every reader takes only enabled servers.
  `running`, set by the workload module, says whether the workload runs
  in the configuration, `service` is where it answers and `egress` the
  policy that lets a pod reach it.
- **paseo-relay**: the [Paseo relay](https://github.com/getpaseo/paseo-relay),
  built from a pinned commit, as one node, behind the Service `paseo-relay`
  on port 4000, plain WebSocket: Paseo encrypts end to end. In the cluster,
  pods labeled `cluster.local/paseo-relay-egress: allow` reach it. From
  outside, clients reach it through the Gateway of `paseo-web` when that
  module is enabled too.
- **paseo**: a headless [Paseo](https://paseo.sh) daemon for scheduled
  agents, with the agent CLIs of `agents` in its image and its home
  directory (`~/.paseo` and the state of the agents) on a volume of 5Gi. It has no
  ingress: clients reach it only through a Paseo relay, by default the
  Service `paseo-relay` in the namespace `paseo-relay` (the environment
  variable `PASEO_RELAY_ENDPOINT`). The pairing links carry
  `homelab.paseo.relay.publicEndpoint`, the address clients reach the
  relay at: the `hostname` of `paseo-web` on port 443, over TLS, when
  `paseo-relay` and `paseo-web` are enabled, to set otherwise
  (`PASEO_RELAY_PUBLIC_USE_TLS` follows `relay.useTls` then). They open
  the web app of `paseo-web` when that module is enabled
  (`PASEO_APP_BASE_URL`), else `https://app.paseo.sh`. Its pods may reach
  the relay and the internet, for the APIs of the models. Clients show the
  daemon under the hostname of its pod, `paseo` by default, which stays
  the same across rollouts. These are set on the instance:

  ```nix
  homelab.kubernetes.submodules.instances.paseo = {
    args.container.env = {
      PASEO_RELAY_ENDPOINT.value = "relay.example.org:4000";
      PASEO_RELAY_PUBLIC_USE_TLS.value = "true";
      PASEO_APP_BASE_URL.value = "https://paseo.example.org";
    };
    config.kubernetes.resources = {
      deployments.paseo.spec.template.spec.hostname = "homelab";
      persistentVolumeClaims.paseo.spec.resources.requests.storage = "20Gi";
    };
  };
  ```

  `settings` goes into `~/.paseo/config.json` at each start, merged over
  what is there, with the keys of
  [the Paseo configuration](https://paseo.sh/docs/configuration). Dictation,
  for example, is on by default and downloads a local speech-to-text model
  at the first start; to turn it off:

  ```nix
  homelab.paseo.settings.features.dictation.enabled = false;
  ```

  `setup-secrets` generates the daemon password into the Secret
  `paseo-secrets` (`PASSWORD`).

  `agents` puts the agent CLIs the daemon runs into the image, each off
  until enabled. `instructions` is text for every agent, and
  `mcpServers` are the MCP servers of every agent, each a `command` with
  `args` and `env`. Each CLI gets them where it reads them:

  - `agents.claude-code`: the instructions in the managed memory of
    Claude Code, `/etc/claude-code/CLAUDE.md`, and the servers in `mcpServers` of
    `~/.claude.json` at each start, replacing servers of the same name.
    `managedSettings` goes to `/etc/claude-code/managed-settings.json`.
    The token is typed in: create one with `claude setup-token`, then
    edit `PASEO_CLAUDE_CODE_OAUTH_TOKEN` in `sudo setup-secrets` (it
    writes the Secret `paseo-claude` and restarts the daemon), or create
    the Secret yourself:

    ```sh
    read -rsp 'Token: ' token
    printf %s "$token" | kubectl -n paseo create secret generic paseo-claude \
      --from-file=CLAUDE_CODE_OAUTH_TOKEN=/dev/stdin
    kubectl -n paseo rollout restart deployment/paseo
    ```

  - `agents.codex`: the instructions as `developer_instructions` and the
    servers as `mcp_servers` in the system config of Codex,
    `/etc/codex/config.toml`, with the keys of `settings`. Codex signs in
    once in the pod and keeps the login on the volume:

    ```sh
    kubectl -n paseo exec -it deploy/paseo -- codex login --device-auth
    ```

    The module writes this config as the source of Codex 0.171.0 reads
    it. Nobody has run Codex with it yet.

  ```nix
  homelab.paseo = {
    agents.claude-code = {
      enable = true;
      managedSettings.permissions.allow = [ "Bash(git status)" ];
    };
    instructions = "Commit with git in ~/Workspace.";
    mcpServers.nixos.command = lib.getExe pkgs.mcp-nixos;
  };
  ```

  `environmentSecrets` hands other secrets of `setup-secrets` to the
  daemon and its agents as environment variables, by variable name and
  source. They go into the Secret `paseo-env`, and a change restarts the
  daemon. The Ghostfolio token of the `ghostfolio` module of
  homelab-finance, for example:

  ```nix
  homelab.paseo.environmentSecrets.GHOSTFOLIO_TOKEN = "GHOSTFOLIO_TOKEN";
  ```

  `homelab.kubernetes.submodules.instances.paseo.args.allowEgress` lets
  the daemon and its agents reach apps in the cluster besides the relay,
  by the names of their egress policies, such as `[ "ghostfolio" ]` for
  the Ghostfolio API at `http://ghostfolio.ghostfolio:3333`. The image has
  Paseo, the enabled agent CLIs and the usual command line tools (bash, coreutils,
  findutils, grep, sed, awk, curl, jq, ripgrep, git, gh and more, listed
  at `extraPackages`);
  `extraPackages` adds tools the agents call, such as `[ pkgs.python3 ]`,
  and `homeFiles` links files into the home directory, such as the
  configuration of a tool.

  `repositories` are GitHub repositories the agents work in, checked out
  under `~/Workspace` on the volume. Before the daemon starts, a container
  clones the missing ones and fetches the others, without touching a
  working tree: no checkout, reset or merge. `git.tokens` gives the pod
  a read-only token, a read-write one or both per GitHub user or
  organization. Each token is typed in, as
  `PASEO_GITHUB_TOKEN_<OWNER>_<RO|RW>` in `sudo setup-secrets` (upper
  case, `-` as `_`), and lands in the Secret `paseo-github`, which the pod
  mounts as `ro/<owner>` and `rw/<owner>` under `git.tokenDirectory`, so a
  new token needs no restart. `git.credentialHelper` is the git credential
  helper that picks from them, and `git.gh` the `gh` of the image, such
  as a wrapper that sets `GH_TOKEN` the same way. Nix fetches with the
  read-only token of each owner, else the read-write one. `git.user` is
  the identity of the commits.

  ```nix
  homelab.paseo = {
    repositories = [
      {
        repo = "nixos-homelab/development";
        path = "homelab/development";
      }
    ];
    git.tokens.nixos-homelab = [ "ro" "rw" ];
    git.credentialHelper = "/path/to/git-credential-helper";
    git.user = {
      name = "Paseo";
      email = "paseo@example.org";
    };
  };
  ```

  `nix.enable` puts Nix in the pod with a separate store, on a volume of
  `nix.storage` (100Gi by default) mounted at `/nix`, substituting from
  cache.nixos.org. The image runs from the `/nix/store` inside it, which the
  volume hides, so before the daemon starts a container copies the store
  paths of the image that the volume lacks into it and registers them,
  with a GC root. Nix then works as a single user on a writable `/nix`,
  and what it builds runs like anything else; builds go without the
  sandbox, which needs user namespaces the pod doesn't get. A container
  beside the daemon collects garbage once a week (`nix.gc.interval`),
  keeping the image, profiles and the GC roots of the agents; the pod
  shares one process namespace, so store paths that running processes use
  stay too.

  The agents get the enabled MCP servers in `homelab.mcp.servers` (see
  **mcp**) of the workloads that run in the configuration, signed in as `paseo`
  where the workload trusts a user name, and the pod may reach those
  workloads. Each credential of a server is typed in under its own name
  in `sudo setup-secrets` and reaches the server as the environment
  variable of that name. A credential with a `source` comes from that
  source instead, and has no source of its own.

  `kubernetes.clusterRoles` binds these ClusterRoles to the ServiceAccount
  `paseo`, whose token the pod mounts, puts kubectl in the image and lets
  the pod reach the API server. kubectl signs in with the token, as no
  kubeconfig is there.

  `beads.package` is br
  ([beads_rust](https://github.com/Dicklesworthstone/beads_rust)), for the
  graph in the checkout `beads.repository`: on the `PATH`, working on that
  graph from any directory, and as the MCP server `beads`.
  `beads.syncPackage` commits and pushes the graph: a container runs it
  with the checkout as argument whenever `.beads/issues.jsonl` changes,
  and every 5 minutes.

  Pair a client with the link `kubectl -n paseo exec deploy/paseo --
  paseo daemon pair` prints.
- **paseo-web**: the Paseo web app, for browsers, at `paseo.<domain>`
  (`hostname`) behind a Gateway with a cert-manager certificate. It is the
  browser build of the same Paseo as the `paseo` module, served by
  static-web-server, and has no daemon of its own: it pairs with daemons
  through their pairing links (`https://paseo.<domain>/#offer=...`) and
  reaches them through the relay the link names, as the phone app does.
  With `paseo-relay` enabled too, the Gateway sends the WebSocket path of
  the relay (`/ws`) to it, so clients reach the web app and the relay at
  the same hostname; the other paths of the relay (`/health`, `/ready`,
  `/metrics`) stay inside the cluster. On start the app also tries a
  daemon at `localhost:6767`, which turns it away unless its
  `daemon.cors.allowedOrigins` lists the origin of the app.
- **homepage**: the layout of the Development section of homepage
  (`homelab.homepage.sections.Development`), against the homepage contract
  of `homelab-shared`.

## Monitoring

With the Alloy, Loki and Grafana modules of `homelab-monitoring` enabled:

- **paseo-relay**: Alloy scrapes the metrics the relay serves at `/metrics`
  on the relay port (`metrics.enable`), and the Workload dashboard gets a
  row with them: whether it admits new connections, open WebSockets and
  sessions, traffic, connections turned away or dropped, and delivery wait.
  Grafana alerts when the relay refuses or closes connections at the
  connection limit or under memory pressure. Its logs (the
  Elixir Logger, with the crash reports of a failed boot) are parsed into
  level and message.
- **paseo**: the daemon serves no metrics. Its logs (pino JSON from the
  worker, plain lines from the supervisor) are parsed into level, message,
  module and error, and Grafana alerts on them: the daemon
  off the relay without getting back on, a crash of the worker (the
  supervisor restarts it inside the container, out of sight of the restart
  alerts of `homelab-monitoring`), and schedules failing to run.
- **paseo-web**: the logs of static-web-server are parsed into level,
  message and component. Requests, and the 404s behind every path the app
  routes itself, are demoted to debug.

Both count toward the `development` area of the Home dashboard. Pod
restarts, unready pods and failed scrapes have the generic alerts of
`homelab-monitoring`.
