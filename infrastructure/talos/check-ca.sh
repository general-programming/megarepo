#!/usr/bin/env bash
# Refuse generated machine configs whose Kubernetes CA is not <cluster>/kubernetes-ca.crt.
# A talsecret.sops.yaml left behind by a CA rotation regenerates the old CA, and
# applying that silently re-trusts every client certificate the rotation revoked.
#
#   check-ca.sh <cluster>
set -euo pipefail

cluster="${1:?usage: check-ca.sh <cluster>}"
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/${cluster}"
want_file="${dir}/kubernetes-ca.crt"

die() { printf 'check-ca: %s\n' "$*" >&2; exit 1; }

# The base64 body of the first PEM certificate on stdin, whitespace removed.
pem_body() {
    awk '/-----BEGIN CERTIFICATE-----/ { on = 1; next } /-----END CERTIFICATE-----/ { exit } on' | tr -d ' \t\r\n'
}

[ -r "$want_file" ] || die "missing $want_file"
want="$(pem_body < "$want_file")"
[ -n "$want" ] || die "$want_file holds no certificate"

shopt -s nullglob
configs=("${dir}"/clusterconfig/*.yaml)
[ "${#configs[@]}" -gt 0 ] || die "no generated configs in ${dir}/clusterconfig (just gen ${cluster})"

bad=0
for f in "${configs[@]}"; do
    # `yq -r` and `length` behave the same in the Python and Go yq; non-v1alpha1 documents print null/0.
    crt="$(yq -r '.cluster.ca.crt' "$f" | grep -v -x -e null -e '---' | head -n 1 || true)"
    accepted="$(yq -r '.cluster.acceptedCAs | length' "$f" | grep -v -x -e 0 -e '---' | head -n 1 || true)"
    if [ -z "$crt" ]; then
        printf 'check-ca: %s: no cluster.ca.crt\n' "${f##*/}" >&2; bad=1
    elif [ "$(printf '%s' "$crt" | base64 -d | pem_body)" != "$want" ]; then
        printf 'check-ca: %s: cluster.ca is not %s (stale talsecret.sops.yaml?)\n' "${f##*/}" "${cluster}/kubernetes-ca.crt" >&2; bad=1
    fi
    if [ -n "$accepted" ]; then
        printf 'check-ca: %s: cluster.acceptedCAs is not empty\n' "${f##*/}" >&2; bad=1
    fi
done
[ "$bad" -eq 0 ] || die "refusing: generated configs do not match the committed Kubernetes CA"
echo "check-ca: ${cluster}: ${#configs[@]} config(s) carry ${cluster}/kubernetes-ca.crt"
