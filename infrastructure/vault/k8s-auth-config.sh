#!/usr/bin/env bash
# Rewrite a kubernetes auth mount's config with a new cluster CA bundle.
#
#   k8s-auth-config.sh <mount> <ca-bundle.pem> <reviewer-jwt-file> [--apply]
#
# The plugin (vault-plugin-auth-kubernetes v0.24.1, path_config.go) builds the
# stored config from each write alone: an omitted field is reset, and
# token_reviewer_jwt cannot be read back. So every write re-supplies the JWT and
# carries the other fields over from the current config. Without --apply this
# prints the plan and writes nothing. The JWT is never printed.
set -euo pipefail
umask 077

die() { printf 'k8s-auth-config: %s\n' "$*" >&2; exit 1; }

bao_cli() {
    if command -v bao >/dev/null 2>&1; then command bao "$@"; else command vault "$@"; fi
}

# SHA-256 of each certificate's DER, i.e. the openssl -fingerprint -sha256 value.
fingerprints() {
    awk '/-----BEGIN CERTIFICATE-----/ { b = ""; on = 1; next }
         /-----END CERTIFICATE-----/ { print b; on = 0; next }
         on { gsub(/[ \t\r]/, ""); b = b $0 }' "$1" |
        while read -r body; do printf '%s' "$body" | base64 -d | sha256sum | cut -c1-64; done
}

[ $# -ge 3 ] || die "usage: k8s-auth-config.sh <mount> <ca-bundle.pem> <reviewer-jwt-file> [--apply]"
mount="$1" ca="$2" jwt="$3" apply="${4:-}"
[ -z "$apply" ] || [ "$apply" = "--apply" ] || die "unknown argument '$apply'"
[[ "$mount" =~ ^[A-Za-z0-9_-]+$ ]] || die "bad mount '$mount'"
[ -r "$ca" ] || die "cannot read $ca"
[ -r "$jwt" ] || die "cannot read $jwt"
ncerts="$(grep -c -- '-----BEGIN CERTIFICATE-----' "$ca" || true)"
[ "$ncerts" -ge 1 ] || die "$ca holds no PEM certificate"
grep -q -- 'PRIVATE KEY' "$ca" && die "$ca contains a private key; pass certificates only"
[[ "$(tr -d '\n' < "$jwt")" =~ ^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$ ]] || die "$jwt is not a JWT"

cur="$(bao_cli read -format=json "auth/${mount}/config")" || die "cannot read auth/${mount}/config"
field() { jq -r --arg k "$1" '.data[$k] | if . == null then "" else tostring end' <<<"$cur"; }
host="$(field kubernetes_host)"
issuer="$(field issuer)"
diss="$(field disable_iss_validation)"
dlocal="$(field disable_local_ca_jwt)"
annot="$(field use_annotations_as_alias_metadata)"
[ -n "$host" ] || die "auth/${mount}/config has no kubernetes_host"
[ "$(jq '.data.pem_keys // [] | length' <<<"$cur")" -eq 0 ] || die "pem_keys is set; carrying it over is not implemented"

printf 'auth/%s/config\n  kubernetes_host=%s\n  issuer=%s\n  disable_iss_validation=%s disable_local_ca_jwt=%s use_annotations_as_alias_metadata=%s\n' \
    "$mount" "$host" "${issuer:-<empty>}" "$diss" "$dlocal" "$annot"
printf '  kubernetes_ca_cert: %s certificate(s)\n' "$ncerts"
fingerprints "$ca" | sed 's/^/    sha256 /'
printf '  token_reviewer_jwt: from %s\n' "$jwt"

if [ "$apply" != "--apply" ]; then
    echo "dry run: nothing written (add --apply)"
    exit 0
fi

bao_cli write "auth/${mount}/config" \
    kubernetes_host="$host" \
    kubernetes_ca_cert=@"$ca" \
    token_reviewer_jwt=@"$jwt" \
    issuer="$issuer" \
    disable_iss_validation="$diss" \
    disable_local_ca_jwt="$dlocal" \
    use_annotations_as_alias_metadata="$annot" >/dev/null

after="$(bao_cli read -format=json "auth/${mount}/config")" || die "wrote, but cannot read it back"
[ "$(jq -r '.data.token_reviewer_jwt_set' <<<"$after")" = "true" ] || die "token_reviewer_jwt_set is not true after the write"
[ "$(jq -r '.data.kubernetes_host' <<<"$after")" = "$host" ] || die "kubernetes_host changed"
[ "$(jq -r '.data.kubernetes_ca_cert' <<<"$after" | grep -c -- '-----BEGIN CERTIFICATE-----')" -eq "$ncerts" ] ||
    die "stored CA bundle does not hold $ncerts certificate(s)"
echo "written and read back: token_reviewer_jwt_set=true, $ncerts CA certificate(s)"
