#!/bin/sh
# Vault identity-token issuer, signing key and roles behind bin/vkube.
# Idempotent; see docs/vkube.md for why each value is what it is.
set -eu

# Must match jwt[].issuer.url in each cluster's KubeAuthenticationConfig.
ISSUER="https://vault-proxy.catgirls.dev:8200"

# The issuer is global to the identity store; never silently move one in use.
current="$(vault read -field=issuer identity/oidc/config)"
if [ -n "$current" ] && [ "$current" != "$ISSUER" ]; then
    echo "identity/oidc/config issuer is already $current; refusing to change it" >&2
    exit 1
fi
vault write identity/oidc/config issuer="$ISSUER"

# verification_ttl must cover the role ttl; rotation pre-publishes the next key.
vault write identity/oidc/key/vkube \
    algorithm=RS256 \
    rotation_period=24h \
    verification_ttl=1h \
    allowed_client_ids=k8s-sea1

oidc="$(vault auth list | awk '$1 == "oidc/" { print $3 }')"
[ -n "$oidc" ] || { echo "no oidc/ auth mount" >&2; exit 1; }

for cluster in sea1; do
    for level in admin view; do
        case $level in
            admin) group="cluster-admin" ;;
            *) group=$level ;;
        esac
        # A missing OIDC alias renders "" and kube-apiserver rejects the token.
        vault write "identity/oidc/role/k8s-$cluster-$level" \
            key=vkube \
            client_id="k8s-$cluster" \
            ttl=15m \
            template="{\"username\": {{identity.entity.aliases.$oidc.name}}, \"groups\": [\"$group\"]}"
    done
done

curl -fsS ${VAULT_CACERT:+--cacert "$VAULT_CACERT"} "$VAULT_ADDR/v1/identity/oidc/.well-known/openid-configuration" \
    | grep -F "\"issuer\":\"$ISSUER/v1/identity/oidc\"" >/dev/null \
    || { echo "discovery document does not advertise $ISSUER/v1/identity/oidc" >&2; exit 1; }
echo "vkube issuer, key and roles in place"
