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
    ...
  };
}
```

## Modules

- **forgejo**: Forgejo with its database in the `postgresql` module of
  `homelab-storage`, local accounts only and registration closed. The web UI
  and SSH share the address of its Gateway: HTTPS on 443, git over SSH on
  port 22 to Forgejo's built-in SSH server. An admin user is created at
  start, with a password `setup-secrets` generates into the Secret
  `forgejo-secrets` (`ADMIN_PASSWORD`).
- **paseo-relay**: the [Paseo relay](https://github.com/getpaseo/paseo-relay),
  built from a pinned commit, as one node. No Gateway: only pods labeled
  `cluster.local/paseo-relay-egress: allow` reach it, client VPN groups
  through their `allowEgress`. Besides the Service `paseo-relay` it has the
  LoadBalancer Service `paseo-relay-external`, which external-dns publishes
  as `paseo-relay.<domain>` (`hostname`), for clients that route only the
  loadbalancer pool. Plain WebSocket on port 4000: Paseo encrypts end to end.
- **paseo**: a headless [Paseo](https://paseo.sh) daemon for scheduled
  Claude Code agents, with the `claude` CLI in its image and its home
  directory (`~/.paseo`, `~/.claude`) on a volume. It has no ingress:
  clients reach it only through a Paseo relay, by default the Service
  `paseo-relay` in the namespace `paseo-relay`. The pairing links carry
  `homelab.paseo.relay.publicEndpoint`, the address clients reach the
  relay at: the `hostname` of `paseo-relay` on port 4000 when that module
  is enabled, to set otherwise. Its pods may reach the relay and the
  internet, for the Anthropic API.

  `settings` goes into `~/.paseo/config.json` at each start, merged over
  what is there, with the keys of
  [the Paseo configuration](https://paseo.sh/docs/configuration). Dictation,
  for example, is on by default and downloads a local speech-to-text model
  (461 MB in 0.19.2) at the first start; to turn it off:

  ```nix
  homelab.paseo.settings.features.dictation.enabled = false;
  ```

  `setup-secrets` generates the daemon password into the Secret
  `paseo-secrets` (`PASSWORD`). The Claude token is typed in: create one
  with `claude setup-token`, then edit `PASEO_CLAUDE_CODE_OAUTH_TOKEN` in
  `sudo setup-secrets` (it writes the Secret `paseo-claude` and restarts
  the daemon), or create the Secret yourself:

  ```sh
  read -rsp 'Token: ' token
  printf %s "$token" | kubectl -n paseo create secret generic paseo-claude \
    --from-file=CLAUDE_CODE_OAUTH_TOKEN=/dev/stdin
  kubectl -n paseo rollout restart deployment/paseo
  ```

  Pair a client with the link `kubectl -n paseo exec deploy/paseo --
  paseo daemon pair` prints. `claude-code` is unfree: allow it in
  `nixpkgs.config.allowUnfreePredicate`.

## Monitoring

With the Alloy, Loki and Grafana modules of `homelab-monitoring` enabled:

- **paseo-relay**: Alloy scrapes the metrics the relay serves at `/metrics`
  on the relay port (`metrics.enable`), and the Workload dashboard gets a
  row with them: whether it admits new connections, open WebSockets and
  sessions, traffic, connections turned away or dropped, and delivery wait.
  Grafana alerts when the relay refuses or closes connections at the
  connection limit or under memory pressure (`alerts.enable`). Its logs (the
  Elixir Logger, with the crash reports of a failed boot) are parsed into
  level and message.
- **paseo**: the daemon serves no metrics. Its logs (pino JSON from the
  worker, plain lines from the supervisor) are parsed into level, message,
  module and error, and Grafana alerts on them (`alerts.enable`): the daemon
  off the relay without getting back on, a crash of the worker (the
  supervisor restarts it inside the container, out of sight of the restart
  alerts of `homelab-monitoring`), and schedules failing to run.

Both count toward the `development` area of the Home dashboard. Pod
restarts, unready pods and failed scrapes have the generic alerts of
`homelab-monitoring`.
