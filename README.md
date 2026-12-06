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
