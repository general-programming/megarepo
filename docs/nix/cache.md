# Binary cache (Attic)

We run a self-hosted [Attic](https://github.com/zhaofengli/attic) binary
cache so machines substitute pre-built closures instead of compiling. Every
NixOS machine trusts it via the `gpNixCache` block in
[`nix/machines/base.nix`](../../nix/machines/base.nix)
([`nix/modules/nix-cache.nix`](../../nix/modules/nix-cache.nix)).

| What                | Where                                                              |
| ------------------- | ------------------------------------------------------------------ |
| Substituter         | `https://attic.owo.me/general-programming`                         |
| Public key          | `general-programming:wrpHyA9Gfx0BSA3vlxeESq+VSP+wvr5zSAgC3rXLN+8=` |
| API endpoint        | `https://attic.owo.me/`                                            |
| Deployment          | `argocd/apps/infra/attic` (fmt2 k8s only, next to its radosgw)     |
| Population          | `argocd/apps/infra/nix-cache-builder` (CronJob on sea1)            |
| Admin token         | Vault `secret/app/attic-admin`                                     |
| S3 creds + JWT key  | Vault `secret/app/attic-secrets`                                   |
| Builder push token  | Vault `secret/app/nix-cache-builder`                               |

The cache is **public for pulls** — no credentials needed to substitute.
Pushing requires a token. Because it is public-read by name, never push a
closure that contains a secret.

## Non-fleet machines

```nix
nix.settings = {
  substituters = [ "https://attic.owo.me/general-programming" ];
  trusted-public-keys = [ "general-programming:wrpHyA9Gfx0BSA3vlxeESq+VSP+wvr5zSAgC3rXLN+8=" ];
};
```

## Architecture

```
nix clients ── https://attic.owo.me ── fmt2 traefik ──▶ attic API ── attic-db (CNPG)
     │                                                      │
     └─ 307 presigned redirect ──▶ http://rgw-fmt2.generalprogramming.org (s3://attic)
```

- `attic` Deployment — API server, behind fmt2 traefik at `attic.owo.me`.
  NAR chunks stream through it. The DNS record is **not** Cloudflare-proxied,
  deliberately: proxying would cap uploads.
- `attic-gc` Deployment — prunes objects not accessed within 3 months, every
  12 hours (`[garbage-collection]` in `server.toml`).
- `attic-db` — CNPG Postgres for chunk/NAR metadata.
- Chunk storage — chunked, zstd-compressed, in S3 bucket `attic` on the fmt2
  ceph radosgw.

Two behaviors worth knowing:

- **Single-chunk NARs are served as 307 redirects** to pre-signed URLs on
  `rgw-fmt2.generalprogramming.org`, published by the `rgw-dns` Ingress as
  the fmt2 rgw nodes' private addresses. Clients must resolve and reach those
  directly, so substitution works from the LAN, site VPN and Tailscale, not
  the public internet.
- **Failure is soft.** Clients set `connect-timeout = 5` and `fallback =
  true`, so if the cache is down builds fall back to cache.nixos.org and
  local compilation. Nothing hard-depends on it.

## Populating the cache

[`nix-cache-builder`](../../argocd/apps/infra/nix-cache-builder/README.md), a
CronJob on sea1 (every 5 minutes), runs `just build_cache` (`nix/justfile`)
whenever `nix/`, `go/`, `go.mod`, `go.sum` or `vendor/` moves on
`main`: it builds every `nixosConfiguration` and pushes each closure, so by
the time comin polls (600s) fleet hosts substitute instead of building. Its
README covers the MTU and Lix traps.

By hand, from `nix/`:

```sh
attic login general-programming https://attic.owo.me/ \
  "$(bao kv get -field=token secret/app/attic-admin)"
just build_cache
```

Ad-hoc paths: `attic push general-programming:general-programming ./result`.
Pushes skip chunks the server already has, so repeats are cheap.

Pushes also skip any path signed by an upstream cache key — the cache is
configured with `cache.nixos.org-1` and `cache.nixos-cuda.org` as upstream
keys (`attic cache info general-programming:general-programming`), so
NVIDIA/CUDA closures substituted from
[cache.nixos-cuda.org](https://cache.nixos-cuda.org) are never re-uploaded.
This only works for paths that carry the upstream signature, i.e. ones the
pushing host substituted rather than built locally — so the pushing host
should have the CUDA cache in its substituters (`nix/modules/nvidia.nix`).

## Tokens

Tokens are stateless RS256 JWTs — there is no revocation, so prefer short
validities for anything scripted. Mint scoped tokens from inside the pod:

```sh
kubectl -n attic exec deploy/attic -- \
  atticadm make-token -f /config/server.toml \
  --sub builder --validity 1y --pull general-programming --push general-programming
```

Rotating `ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64` in
`secret/app/attic-secrets` invalidates **all** issued tokens, including the
admin token and the builder's push token.

## Troubleshooting

- **`nix copy`/substitution says the path doesn't exist right after a
  push**: nix negative-caches missing narinfos; retry with `--refresh`.
- **HTTP 307 + "Could not resolve hostname" on NAR downloads**: the client
  can't resolve `rgw-fmt2.generalprogramming.org` — it must use a resolver
  that sees the public zone.
- **TLS to `attic.owo.me` hangs after the ClientHello from a sea1 pod**: the
  jumbo pod MTU, not Attic — see the nix-cache-builder README.
- **Pods crashlooping after a secret change**: check
  `kubectl -n attic logs deploy/attic`; DB migrations run in an
  initContainer, config parse errors print the offending TOML line.
- Full bootstrap runbook (bucket creation, cache creation, key extraction):
  [`argocd/apps/infra/attic/README.md`](../../argocd/apps/infra/attic/README.md).
