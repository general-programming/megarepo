# sea1 Consul ACLs

Phases 1-3 are applied: ACLs on in permissive mode (`default_policy = "allow"`),
the bootstrap token stored, and scoped policies and tokens wired into vmagent
and sea1-core. **Phase 4, the flip to deny, needs human sign-off.** Re-check its
preconditions right before it:

1. sea1-core's `consul catalog services` succeeds (BPF masquerading; see
   `docs/bpf-masquerade-sea1.md` and `.claude/skills/consul-sea1/SKILL.md`).
2. sea1-core runs with `acl.tokens.agent` (rendered by `nix/modules/vault-agent.nix`,
   never in `consul.nix` directly) and its `node_exporter` registration passes.
3. vmagent's consul SD returns a non-empty target list *with* its token.

## Topology

The servers are a chart-managed StatefulSet on the three Talos nodes
(`argocd/apps/infra/consul/sea1/consul.yaml`); sea1-core is the only agent
outside the chart. So:

1. **The chart can manage ACLs.** `global.acls.manageSystemACLs` drives a
   `server-acl-init` job that reaches the servers; chart-managed tokens are the
   default answer.
2. **No agent HTTP API on the LAN.** Server pods publish only
   8300/8301/8302/8502 as hostPorts; `:8500` is the `consul-http` ClusterIP,
   in-cluster only.
3. **firewalld is not the network control.** The Talos ingress firewall is; see
   `talos-ingress-firewall.draft.yaml`.

The gossip pool is IPv4 on `10.3.2.0/23`; the servers bind `0.0.0.0` and
advertise `status.hostIP`.

## Why bother

The agent banner before any of this:

```
Gossip Encryption: false
      ACL Enabled: false
ACL Default Policy: allow
        HTTPS TLS: Verify Incoming: false, Verify Outgoing: false
 Internal RPC TLS: Verify Incoming: false, Verify Outgoing: false
```

Anything that can reach the API can read and write the KV store, register or
deregister catalog entries, and force other agents to leave. Permissive mode
does not close that — only phase 4 does. What phases 1-3 buy is the ability to
reach phase 4 without an outage.

## Phase 1 — enable ACLs in permissive mode

Lives in `argocd/apps/infra/consul/sea1/consul.yaml` as `server.extraConfig`.
`acl.enabled = true` with `default_policy = "allow"`, so nothing breaks yet.
`acl-values.draft.yaml` keeps the same block for reference.

This is a rolling restart of the server StatefulSet. Take one pod at a time and
confirm quorum between each:

```sh
kubectl -n consul exec sea1-server-0 -- consul operator raft list-peers
```

## Phase 2 — bootstrap, still permissive

`consul acl bootstrap` prints the SecretID exactly once and cannot be repeated.
Losing it before phase 4 means a `consul acl bootstrap-reset` against the raft
index — recoverable, but only with server filesystem access. It is stored twice:

- Vault, `secret/infra/consul-sea1/bootstrap-token` (`secret_id`, `accessor_id`)
- the `consul-bootstrap-acl-token` Secret in the `consul` namespace, which is
  what `global.acls.bootstrapToken` reads at phase 4

The Secret is deliberately **not** in git and not ArgoCD-managed; it is
annotated with its Vault source.

## Phase 3 — policies and tokens, still permissive

```sh
consul acl policy create -name anonymous         -rules @policies/anonymous.hcl
consul acl policy create -name metrics-discovery -rules @policies/metrics-discovery.hcl

# sea1-core is the one agent the chart does not manage
# (NixOS, nix/machines/sea1-core/consul.nix)
consul acl policy create -name agent-sea1-core \
  -rules @<(sed 's/NODE_NAME/sea1-core/' policies/agent-node.hcl)
consul acl token create -description "agent sea1-core" -policy-name agent-sea1-core
```

Attach the anonymous policy to the built-in anonymous token:

```sh
consul acl token update -id 00000000-0000-0000-0000-000000000002 -policy-name anonymous
```

All three policies and both tokens exist, and `anonymous` is attached to the
built-in anonymous token (`00000000-0000-0000-0000-000000000002`). Tokens are in
Vault under `secret/infra/consul-sea1/token-*`.

Then wire the two consumers, both of which are repo changes:

- **vmagent** — DONE. `tokenRef` in
  `argocd/apps/infra/victoriametrics/sea1/sea1_scrape.yaml`, fed by a
  `VaultStaticSecret` from `secret/app/consul-sea1/metrics-discovery`.
  Verified: vmagent's generated config carries the minted SecretID as
  `bearer_token`, and `consul acl token read -self` with it returns the
  `metrics-discovery` policy.
- **sea1-core** — DONE. Vault Agent renders the existing scoped token into
  `/run/vault-agent/consul-acl.json` with mode 0600. systemd `LoadCredential`
  passes it to Consul for `acl.tokens.agent` and
  `acl.tokens.config_file_service_registration`. The agent policy grants
  `node_exporter` write permission as well as its own node write. The default
  token remains anonymous, so local reads do not inherit registration writes.
  `ConditionPathExists` defers startup until the first template render; its
  callback starts Consul. Verify the live credential path and service health.

An explicit read policy overrides the permissive default for writes. The
anonymous node/service read rules therefore already reject registration:
`default_policy = "allow"` does not make a missing agent token harmless.

## Phase 4 — flip to deny (needs sign-off)

Do not begin until the three preconditions at the top of this file hold. This is
the lockout step: it is the only phase that can take `.consul` DNS down
fleet-wide, and it does so silently.

Swap the phase 1 block for the phase 4 block in `acl-values.draft.yaml`
(`global.acls.manageSystemACLs: true` plus `bootstrapToken`). **There is no
permissive setting of `manageSystemACLs` — turning it on writes
`default_policy = "deny"` into the server config. Enabling it *is* the flip.**

### What breaks if phase 3 is incomplete

Registered state is small, which keeps the blast radius narrow: the only
service in the catalog is `node_exporter`, and the only agent outside the chart
is `sea1-core`.

1. **`.consul` DNS, fleet-wide.** Highest blast radius. Consul DNS answers
   unauthenticated queries as the anonymous token, and every NixOS dnsmasq
   forwards `/consul/` and `/consul.generalprogramming.org/` to
   `127.0.0.1#8600` (`nix/modules/dns/default.nix`). CoreDNS in sea1 forwards
   `consul:53` to sea1-core, which forwards to its own agent. If the anonymous
   token loses `node_prefix`/`service_prefix` read, resolution stops — and not
   only in sea1.
2. **node_exporter scrape targets, silently.** vmagent's consul SD discovers an
   empty target list and stops scraping with no error and no series. Confirm
   targets after the flip; do not assume.
3. **sea1-core's anti-entropy.** Without its own token it cannot sync its node
   registration or checks. Symptom is `Coordinate update error` and its
   `node_exporter` registration quietly leaving the catalog — which is item 2
   again, by a different route.

Rollback is the phase 1 block and a rolling restart. Policies and tokens can
stay in place.

### Checked and NOT a problem

- **Gossip.** ACLs govern the API, not the serf pool. Enabling them will not
  affect membership — and will not secure it either. See `gossip-encryption.md`.
- **Consul sessions.** None exist (`/v1/session/list` is empty).
- **Patroni KV (`postgresql-common/16-sea1/`).** Looks abandoned rather than
  live: zero sessions, static `status`, `ModifyIndex` untouched for about half
  the cluster's history. Consistent with Postgres having moved to CNPG.
  **Confirm before trusting this** — if it were live, denying
  `key_prefix "postgresql-common/"` would break leader election. If it is dead
  it should be deleted; today it is world-writable.

## Source networks

Prefixes below are from NetBox (`ipam/prefixes`), not guessed.

| network | v4 | v6 | consul agents |
|---|---|---|---|
| sea1 internal | `10.3.2.0/23` | `2602:fa6d:10:ffff::/116` | 3 servers, sea1-core |
| sea1 k8s pods | `10.244.0.0/16` | `fd40:10:244::/56` | the server pods themselves |
| sea1 public (Cofractal) | `199.255.18.160/27` | — | none |
| fmt2 | `10.3.4.0/23`, `10.65.67.0/24`, `10.255.1.0/24` | `2a0d:1a43:{f,dab,c010,4242}::/48` | separate DC |
| Wobscale | `10.3.6.0/27`, `209.251.245.0/24` | `2620:fc:c000::/48` | none since `sea1-k8s-103-0` left |

The pod network has to be in any allow list even though it looks like it should
not: the server pods sit on it and reach each other by pod IP through the
headless service before they learn each other's advertised node address.

**On including fmt2.** It was asked for, and it is listed above, but it does not
belong in an allow list yet. fmt2 is a separate and *unfederated* consul DC —
`/v1/catalog/datacenters` on a sea1 server returns `["sea1"]` and nothing else,
so no fmt2 host has any reason to reach sea1's API or its serf pool. With gossip
encryption still off, opening serf to a WAN-reachable prefix lets anything in
that prefix join the pool as a trusted member. Revisit when either the DCs are
actually federated or `encrypt` is on. Cofractal is excluded for a different
reason: it is sea1's own *public* transit, not a separate internal site, and a
public /27 in a write allow list is strictly worse than leaving it out.

**Consul ACL tokens cannot be CIDR-bound.** There is no `token_bound_cidrs`
equivalent — a token is valid from anywhere it is presented. Network scoping
comes from two other places:

1. `http_config.allow_write_http_from`, which restricts the *write* HTTP
   endpoints by source CIDR. It is in the phase 1 block of
   `acl-values.draft.yaml`. It gates HTTP writes only — not RPC (`:8300`) and
   not gossip (`:8301`).
2. The Talos ingress firewall, for 8300/8301/8302. See
   `talos-ingress-firewall.draft.yaml`, and read its pre-flight note first:
   `ingress: block` is node-wide default-deny, not consul-scoped.

## Not covered here, but needed

ACLs authenticate the **API**. With `encrypt` unset, any host that can reach
`:8301` can still join the LAN pool and be trusted as a member. On a flat LAN
that is the bigger of the two holes. See `gossip-encryption.md`.

RPC/HTTP TLS (`verify_incoming`, `verify_outgoing`) is a larger lift and wants
the GP Root CA / Vault PKI behind it. Separate piece of work.

## Files

| file | purpose |
|---|---|
| `acl-values.draft.yaml` | the helm values, split into the phase 1 and phase 4 blocks |
| `talos-ingress-firewall.draft.yaml` | the network half; replaces the firewalld plan |
| `gossip-encryption.md` | the other half of securing the pool |
| `policies/anonymous.hcl` | keeps `.consul` DNS resolving under deny; withholds KV and all writes |
| `policies/agent-node.hcl` | per-agent token template; only sea1-core needs it now |
| `policies/metrics-discovery.hcl` | vmagent consul SD |
