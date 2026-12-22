---
name: external-dns
description: Diagnose ExternalDNS reconciliation and storage endpoint DNS in sea1.
---

# ExternalDNS

The Deployment is `argocd/apps/infra/external-dns/base/external-dns-deployment.yaml`.
Resources use `external-dns.alpha.kubernetes.io/` annotations. ExternalDNS 0.22
changed its default prefix; preserve the explicit
`--annotation-prefix=external-dns.alpha.kubernetes.io/` until all annotations
are migrated together. Ignoring target annotations can publish an ingress VIP
instead of private storage addresses, or attempt an A record over an existing
CNAME (Cloudflare error 81054).

Before changing DNS reconciliation, render the overlay and run the controller
with its existing credentials and `--dry-run --once`. Review the proposed
provider changes, then verify the live deployment arguments and Argo sync.
Never print the Cloudflare token.
