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
