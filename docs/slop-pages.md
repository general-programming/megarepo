# Pages on slop.owo.me

A folder of static files becomes `https://<name>.slop.owo.me`. For prototypes,
readable by everyone on the tailnet. Do not publish secrets or private data.

## Publish

```sh
bin/slop publish <folder> <name>
```

The folder needs an `index.html`. The command prints the address. Run it again to
replace the site: files that are no longer in the folder disappear. A site can be
64 MB. Names use a-z, 0-9 and dashes; `publish` is taken.

The machine has to be on the tailnet. The token comes from `SLOP_TOKEN`, or else
from `secret/app/slop` in OpenBao with your own login. It can write every site.

## Remove

```sh
bin/slop remove <name>
```

## Restore

If you still have the folder, publish it again. Otherwise every version is in the
log, also of removed sites:

```sh
pages() { kubectl --context vkube-admin@sea1 -n slop exec deploy/slop -c git-pages -- git-pages -no-config "$@"; }
pages -audit-log | grep ' <name>.slop.owo.me/'
pages -audit-rollback <id>    # the id of a CommitManifest line
```

A restored version can take a minute to show, plus one reload.

The files are in the Ceph bucket `slop`, with no copy elsewhere. Old versions stay
until the bucket is full at 20 GiB; git-pages 0.9.1 cannot delete unused files.

## How it runs

`argocd/apps/erin-apps/slop`: one pod with [git-pages](https://git-pages.org) and
Caddy. git-pages has no token of its own, so it listens on loopback, and Caddy
accepts writes only at `publish.slop.owo.me/<name>` with the token. All other names
are read-only. ExternalDNS points `*.slop.owo.me` at the Tailscale proxy.

To change the token, write a new `PUBLISH_TOKEN` to `secret/app/slop`. The pod
restarts with it within a few minutes.

```sh
openssl rand -hex 32 | tr -d '\n' | bao kv put -mount=secret app/slop PUBLISH_TOKEN=-
```

## Open one site to the internet

Nothing is open today. Cloudflare's certificate does not cover names below
`slop.owo.me`, so use `traefik-direct`, as `attic.owo.me` does. In one pull request:

1. In the Caddyfile, a plain HTTP listener on its own port for that one host name,
   read-only like the others.
2. A ClusterIP Service for that port, and an Ingress of class `traefik-direct` for
   the host name, with the `slop-tls` certificate and the public addresses that the
   Ingress of attic names in `external-dns.alpha.kubernetes.io/target`.
3. In `traefik-direct.yaml`, the namespace `slop` in the list and a Role like that
   of attic. It lets traefik-direct read the Secrets of the namespace.
4. In the network policy, that port from `host` and `remote-node`.

The site's own DNS record then wins over the wildcard. Other sites and publishing
stay on the tailnet. To close it, revert and delete the DNS record by hand:
ExternalDNS here never deletes.
