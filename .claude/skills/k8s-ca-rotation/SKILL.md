---
name: k8s-ca-rotation
description: Rotate the Kubernetes API CA on the fmt2 or sea1 Talos cluster so every client certificate it issued is refused — the talosctl rotate-ca traps, the Vault kubernetes-auth update, what must be restarted afterwards, and the sops talsecret update that stops the old CA coming back. Use when revoking admin kubeconfigs or leaked client certs, or when a cluster's CA and Vault or talsecret disagree.
---

# Kubernetes CA rotation

Runbook with every command: `docs/k8s-ca-rotation.md`. Both clusters were
rotated with it; the rotation itself takes 2-3 minutes and moves no guest.

## Traps

- `talosctl rotate-ca` prints the old and new CA **private keys** to stdout,
  in dry-run too. Redirect to a private file; that file is the only source of
  the new key for `talsecret.sops.yaml`.
- Every flag default is wrong for this: pass `--dry-run`, `--talos=false`,
  `--kubernetes=true`, `--with-docs=false`, `--with-examples=false`.
- Use talosctl v1.14.6 or newer. v1.14.5 can drop the old CA before
  kube-controller-manager holds a new-CA cert, stranding kubelets.
- A Vault kubernetes-auth config write resets every field it omits, including
  the unreadable reviewer JWT. Use `infrastructure/vault/k8s-auth-config.sh`:
  old+new CA bundle as soon as phase 1 starts, new CA alone afterwards.
- `kube-system/extension-apiserver-authentication` keeps the old CA forever
  (the apiserver only merges into it). Delete it; it is recreated in seconds.
- A stale `talsecret.sops.yaml` puts the old CA back on the next apply.
  `check-ca.sh` (run by `just gen/diff/apply`) refuses that once
  `kubernetes-ca.crt` is updated; compare key hashes, never keys.
- sops ignores `VAULT_ADDR`; run `infrastructure/vault/vault-connect-proxy.py`
  and set `HTTPS_PROXY`. Unset it before the next kubectl call.

## What needs a restart afterwards

CoreDNS, Reloader, local-path-provisioner, metrics-server, the Vault Secrets
Operator, **all of ArgoCD**, and every Tailscale proxy pod (delete pods one at
a time; the operator reverts a `rollout restart` of the connector). Everything
else reloaded the CA by itself within about five minutes: scan logs for
`x509: certificate signed by unknown authority` over a fresh minute before
restarting more.

The old kubeconfig context dies at phase 2, so helpers that use the default
context fail: re-run `vkube kubeconfig <cluster> admin` and switch to it.
