#!/usr/bin/env bash
# The megarepo deploy key is ArgoCD's secret zero: Argo needs it to pull the
# repo that configures everything else, so nothing in-cluster can deliver it.
#
#   repo-key.sh store <cluster> <keyfile>   # human seeds Vault from a private key file
#   repo-key.sh save  <cluster>             # copy the key a cluster already uses into Vault
#   repo-key.sh seed  <cluster>             # Vault -> the cluster's Argo repository Secret
#   repo-key.sh check <cluster>             # compare Vault's key with the cluster's
#
# The private key is never printed; only its public fingerprint is.
set -euo pipefail
umask 077

REPO_URL="git@github.com:general-programming/megarepo.git"
# Argo names a repository Secret after a hash of its URL; a second name for the
# same URL would be a conflicting duplicate.
SECRET="repo-2664472272"
# Outside app/, apps/ and shared/, which the in-cluster k8s-read policy can read.
VAULT_PATH="bootstrap/argocd"

die() { printf 'repo-key: %s\n' "$*" >&2; exit 1; }

bao_cli() {
    if command -v bao >/dev/null 2>&1; then command bao "$@"; else command vault "$@"; fi
}

kube() { kubectl --context "${REPO_KEY_CONTEXT:-vkube-admin@$cluster}" -n argocd "$@"; }

# Public fingerprint of the private key on stdin.
fingerprint() {
    local tmp
    tmp="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/repo-key.XXXXXX")"
    # ssh-keygen wants a trailing newline; Argo does not care, so stored keys may lack one.
    { cat; echo; } >"$tmp"
    ssh-keygen -y -f "$tmp" 2>/dev/null | ssh-keygen -l -f /dev/stdin | awk '{print $2, $4}' || { rm -f "$tmp"; return 1; }
    rm -f "$tmp"
}

from_vault() { bao_cli kv get -mount=secret -field=sshPrivateKey "$VAULT_PATH/$cluster"; }
from_cluster() { kube get secret "$SECRET" -o jsonpath='{.data.sshPrivateKey}' | base64 -d; }
to_vault() { bao_cli kv put -mount=secret "$VAULT_PATH/$cluster" sshPrivateKey=- >/dev/null; }

[ $# -ge 2 ] || die "usage: repo-key.sh store|save|seed|check <cluster> [keyfile]"
cmd="$1" cluster="$2"
[[ "$cluster" =~ ^[a-z0-9-]+$ ]] || die "bad cluster name '$cluster'"

case "$cmd" in
store)
    file="${3:-}"
    [ -r "$file" ] || die "store needs a readable private key file"
    fp="$(fingerprint <"$file")" || die "$file is not a private key ssh-keygen can read"
    to_vault <"$file"
    echo "stored secret/$VAULT_PATH/$cluster: $fp"
    echo "add its public half as a read-only deploy key on the repository, then: repo-key.sh seed $cluster"
    ;;
save)
    key="$(from_cluster)" || die "cannot read $SECRET from $cluster"
    [ -n "$key" ] || die "$SECRET on $cluster holds no sshPrivateKey"
    fp="$(fingerprint <<<"$key")" || die "the key in $SECRET is not readable by ssh-keygen"
    to_vault <<<"$key"
    echo "saved $cluster's live key to secret/$VAULT_PATH/$cluster: $fp"
    ;;
seed)
    key="$(from_vault)" || die "no key at secret/$VAULT_PATH/$cluster (repo-key.sh store $cluster <keyfile>)"
    fp="$(fingerprint <<<"$key")" || die "the key in Vault is not readable by ssh-keygen"
    kubectl create secret generic "$SECRET" --namespace argocd --dry-run=client -o yaml \
        --from-literal=type=git --from-literal=name=megarepo --from-literal=url="$REPO_URL" \
        --from-file=sshPrivateKey=/dev/stdin <<<"$key" |
        kubectl label --local -f - -o yaml argocd.argoproj.io/secret-type=repository |
        # Server-side: a client-side apply would copy the key into last-applied-configuration.
        kube apply --server-side --force-conflicts --field-manager=repo-key -f - >/dev/null
    echo "seeded $SECRET on $cluster: $fp"
    ;;
check)
    vault_fp="$(from_vault | fingerprint)" || die "no readable key at secret/$VAULT_PATH/$cluster"
    live_fp="$(from_cluster | fingerprint)" || die "no readable key in $SECRET on $cluster"
    echo "vault:   $vault_fp"
    echo "cluster: $live_fp"
    [ "$vault_fp" = "$live_fp" ] || die "$cluster runs a different key from the one in Vault"
    ;;
*) die "unknown command '$cmd'" ;;
esac
