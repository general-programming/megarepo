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
| Deployment          | `argocd/apps/infra/attic/sea1`     |
| Population          | `argocd/apps/infra/nix-cache-builder` (CronJob on sea1)            |
| Admin token         | Vault `secret/app/attic-admin`                                     |
| JWT key             | Vault `secret/app/attic-secrets`                                   |
| S3 credentials      | Secret `attic-bucket` from the sea1 ObjectBucketClaim              |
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
Nix clients → https://attic.owo.me → sea1 traefik-direct → proxy → Attic → CNPG
                                                         │        │
                                                         └→ RGW ←─┘
```

- The unproxied hostname avoids Cloudflare body limits on large uploads.
  cert-manager manages the direct ingress certificate. The builder and
  external clients use the same HTTPS endpoint.
- Attic streams multi-chunk NARs. For a single chunk the proxy consumes
  the signed 307 response internally. Clients never need route access to
  RGW. Chunks use zstd compression in the sea1 `attic` bucket.
- `attic-gc` prunes objects unused for three months every 12 hours.
- **Failure is soft.** Clients set `connect-timeout = 5` and `fallback =
  true`, so if the cache is down builds fall back to cache.nixos.org and
  local compilation. Nothing hard-depends on it.

## Populating the cache

[`nix-cache-builder`](../../argocd/apps/infra/nix-cache-builder/README.md), a
CronJob on sea1 (every 5 minutes), runs `just build_cache` (`nix/justfile`)
whenever `nix/`, `go/`, `go.mod`, `go.sum` or `vendor/` moves on
`main`. It pushes each closure whose NixOS host platform matches the builder's
Nix system. Other platforms build locally unless the same recipe runs on a
matching builder. A failed host does not block later hosts, but the job fails
and retries on the next tick.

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
kubectl --context=vkube-admin@sea1 -n attic exec deploy/attic -c attic -- \
  atticadm make-token -f /config/server.toml \
  --sub builder --validity 1y --pull general-programming --push general-programming
```

Rotating `ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64` in
`secret/app/attic-secrets` invalidates **all** issued tokens, including the
admin token and the builder's push token.

## Troubleshooting

- **`nix copy`/substitution says the path doesn't exist right after a
  push**: nix negative-caches missing narinfos; retry with `--refresh`.
- **HTTP 307 or 502 on single-chunk downloads** — check the service targets
  the proxy on port 8081 and the RGW hostname in its configuration matches
  the Attic endpoint. Keep signed redirects out of logs.
- **TLS name mismatch inside sea1** — test each A and AAAA address from
  the builder network as well as externally. See the Attic runbook.
- **Pods crashlooping after a secret change**: check
  `kubectl --context=vkube-admin@sea1 -n attic logs deploy/attic -c attic`; DB migrations run in an
  initContainer, config parse errors print the offending TOML line.
- Full bootstrap runbook (bucket creation, cache creation, key extraction):
  [`argocd/apps/infra/attic/README.md`](../../argocd/apps/infra/attic/README.md).
