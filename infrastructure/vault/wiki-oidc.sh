#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
test "$(bao read -field=issuer identity/oidc/config)" = https://vault-proxy.catgirls.dev:8200
bao policy write vso-sea1-nepeat-wiki policy-vso-sea1-nepeat-wiki.hcl
bao write identity/oidc/key/dokuwiki algorithm=RS256 rotation_period=24h \
    verification_ttl=1h allowed_client_ids=dokuwiki
agents=(antigravity capy claude-code codex dsh hermes omp opencode)
for agent in "${agents[@]}"; do
    bao write "identity/oidc/role/wiki-$agent" key=dokuwiki client_id=dokuwiki ttl=1h \
        template="{\"agent\":\"$agent\"}"
done
if ! bao kv get secret/app/dokuwiki/policy >/dev/null 2>&1; then
    jq -cn --args '{agents: ($ARGS.positional | map({key: ., value: 0}) | from_entries | tojson)}' \
        "${agents[@]}" | bao kv put -cas=0 secret/app/dokuwiki/policy -
fi
